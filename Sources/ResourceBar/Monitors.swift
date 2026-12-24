import CMetrics
import Darwin
import Foundation
import IOKit
import IOKit.ps

struct CPUSample {
    let busyTicks: Double
    let totalTicks: Double
}

struct MemoryPressureSnapshot {
    let pressurePercent: Int
    let freeLevelPercent: Int?

    var pressure: Double {
        Double(pressurePercent) / 100
    }
}

struct DiskCounters {
    /// Identifies the drive, because totals from different drives cannot be compared.
    let driveID: UInt64
    let readBytes: UInt64
    let writtenBytes: UInt64
    let timestamp: Date
}

struct DiskSnapshot {
    let readBytesPerSecond: UInt64
    let writeBytesPerSecond: UInt64
}

struct ProcessorTemperatureSnapshot {
    let celsius: Double?
    let sensorCount: Int
}

struct BatterySnapshot {
    /// Nil on Macs without a battery.
    let chargePercent: Int?
    let secondsRemaining: TimeInterval?
    let isCharging: Bool
    let isOnAC: Bool
    let temperatureCelsius: Double?
    var batteryPowerWatts: Double?
    let adapterInputWatts: Double?
    let adapterWatts: Double?
}

struct FanSnapshot {
    let rpms: [Double]

    var maxRPM: Double? {
        rpms.max()
    }
}

struct NetworkCounters {
    /// macOS keeps these totals in 32 bits, so they wrap every 4 GB.
    struct Interface {
        let receivedBytes: UInt32
        let sentBytes: UInt32
    }

    let interfaces: [String: Interface]
    let timestamp: Date

    /// Bytes moved since `earlier`. Interfaces are compared one by one, so one
    /// that appears or comes back does not count its whole history as new traffic.
    func bytes(since earlier: NetworkCounters) -> (received: UInt64, sent: UInt64) {
        var received: UInt64 = 0
        var sent: UInt64 = 0
        for (name, current) in interfaces {
            guard let previous = earlier.interfaces[name] else {
                continue
            }
            received += Self.delta(from: previous.receivedBytes, to: current.receivedBytes)
            sent += Self.delta(from: previous.sentBytes, to: current.sentBytes)
        }
        return (received, sent)
    }

    static func delta(from old: UInt32, to new: UInt32) -> UInt64 {
        // Falling from a low total is a reset, not a wrap.
        if new < old, old < UInt32.max / 2 {
            return 0
        }
        return UInt64(new &- old)
    }
}

struct NetworkSnapshot {
    let downBytesPerSecond: UInt64
    let upBytesPerSecond: UInt64

    var totalBytesPerSecond: UInt64 {
        downBytesPerSecond + upBytesPerSecond
    }
}

final class SystemMonitor {
    // Each mach_host_self() call takes another reference, so ask only once.
    private let host = mach_host_self()

    private var previousCPU: CPUSample?
    private var previousNetwork: NetworkCounters?
    private var previousDisk: DiskCounters?

    // Fallback when the SMC key list cannot be read: Intel package keys and
    // the M4 Pro core keys this app was first tuned on.
    private let fallbackProcessorTemperatureKeys = [
        "TCMX", "TC0P", "TC0E",
        "TpxB", "Tpx9", "TpxC", "Tp2R", "Tp2G", "Te06", "Te05", "Te0S"
    ]

    // Apple renames its CPU sensors with every chip generation, so the keys are
    // discovered at runtime: Tp (performance cores), Te (efficiency cores) and
    // Tf (M3-era cores), plus the Intel keys above.
    private lazy var processorTemperatureKeys: [String] = {
        let maxKeys: Int32 = 512
        var buffer = [CChar](repeating: 0, count: Int(maxKeys) * 4)
        let count = Int(ResourceBarSMCTemperatureKeys("TpTeTf", &buffer, maxKeys))
        guard count > 0 else {
            return fallbackProcessorTemperatureKeys
        }

        let discovered = (0..<count).map { index in
            String(decoding: buffer[(index * 4)..<(index * 4 + 4)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return Array(Set(discovered + fallbackProcessorTemperatureKeys)).sorted()
    }()

    // Some keys report a fixed placeholder (for example 40.0 on M4 Pro) instead
    // of a live reading. A key counts as live once its value has changed.
    private var firstTemperatureReadings: [String: Double] = [:]
    private var liveTemperatureKeys: Set<String> = []
    private var temperatureWarmUpEnd: TimeInterval?

    func cpuUsage() -> Double {
        guard let current = readCPUSample() else {
            return 0
        }

        defer { previousCPU = current }

        guard let previousCPU else {
            return 0
        }

        let busyDelta = current.busyTicks - previousCPU.busyTicks
        let totalDelta = current.totalTicks - previousCPU.totalTicks

        guard totalDelta > 0 else {
            return 0
        }

        return max(0, min(1, busyDelta / totalDelta))
    }

    func memoryPressureSnapshot() -> MemoryPressureSnapshot {
        let freeLevel = Int(ResourceBarMemoryFreeLevel())
        if freeLevel >= 0 {
            return MemoryPressureSnapshot(
                pressurePercent: max(0, min(100, 100 - freeLevel)),
                freeLevelPercent: freeLevel
            )
        }

        return fallbackMemoryPressureSnapshot()
    }

    func diskSnapshot() -> DiskSnapshot {
        let current = readDiskCounters()
        defer { previousDisk = current }

        guard let previousDisk, previousDisk.driveID == current.driveID else {
            return DiskSnapshot(readBytesPerSecond: 0, writeBytesPerSecond: 0)
        }

        let elapsed = current.timestamp.timeIntervalSince(previousDisk.timestamp)
        guard elapsed > 0 else {
            return DiskSnapshot(readBytesPerSecond: 0, writeBytesPerSecond: 0)
        }

        let readDelta = current.readBytes >= previousDisk.readBytes
            ? current.readBytes - previousDisk.readBytes
            : 0
        let writeDelta = current.writtenBytes >= previousDisk.writtenBytes
            ? current.writtenBytes - previousDisk.writtenBytes
            : 0

        return DiskSnapshot(
            readBytesPerSecond: UInt64(Double(readDelta) / elapsed),
            writeBytesPerSecond: UInt64(Double(writeDelta) / elapsed)
        )
    }

    func fanSnapshot() -> FanSnapshot {
        let count = Int(ResourceBarFanCount())
        guard count > 0 else {
            return FanSnapshot(rpms: [])
        }

        let rpms = (0..<min(count, 8)).compactMap { index -> Double? in
            let rpm = ResourceBarFanRPM(Int32(index))
            return rpm >= 0 ? rpm : nil
        }

        return FanSnapshot(rpms: rpms)
    }

    func processorTemperatureSnapshot() -> ProcessorTemperatureSnapshot {
        var readings: [String: Double] = [:]

        for key in processorTemperatureKeys {
            let celsius = key.withCString { ResourceBarSMCTemperature($0) }
            guard celsius > 0, celsius < 125 else {
                continue
            }

            readings[key] = celsius
            if let first = firstTemperatureReadings[key] {
                if first != celsius {
                    liveTemperatureKeys.insert(key)
                }
            } else {
                firstTemperatureReadings[key] = celsius
            }
        }

        // After a warm-up, stop polling keys that never changed, to keep each
        // refresh cheap. The warm-up is timed, so idle cores get the same chance
        // to report a change at every refresh speed.
        let now = ProcessInfo.processInfo.systemUptime
        if let end = temperatureWarmUpEnd {
            if now >= end, !liveTemperatureKeys.isEmpty {
                processorTemperatureKeys = processorTemperatureKeys.filter { liveTemperatureKeys.contains($0) }
                temperatureWarmUpEnd = .infinity
            }
        } else {
            temperatureWarmUpEnd = now + 120
        }

        let liveReadings = readings.filter { liveTemperatureKeys.contains($0.key) }
        let temperatures = liveReadings.isEmpty ? Array(readings.values) : Array(liveReadings.values)
        return ProcessorTemperatureSnapshot(celsius: temperatures.max(), sensorCount: temperatures.count)
    }

    /// Battery power from the SMC, which updates about once a second. The battery
    /// driver's own values only change about once a minute. Positive is into the
    /// battery, negative is out of it.
    func liveBatteryPowerWatts() -> Double? {
        var watts = 0.0
        return ResourceBarSMCBatteryPower(&watts) == 1 ? watts : nil
    }

    func batterySnapshot() -> BatterySnapshot {
        var chargePercent: Int?
        var isCharging = false
        var isOnAC = false
        var reportedSecondsRemaining: TimeInterval?

        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                    continue
                }

                isCharging = isCharging || boolValue(description["Is Charging"])
                if description["Type"] as? String == "InternalBattery",
                   let capacity = intValue(description["Current Capacity"]),
                   let maximum = intValue(description["Max Capacity"]),
                   maximum > 0 {
                    chargePercent = Int((Double(capacity) / Double(maximum) * 100).rounded())
                }
                if let state = description["Power Source State"] as? String {
                    isOnAC = isOnAC || state == "AC Power"
                }

                if reportedSecondsRemaining == nil,
                   let minutes = intValue(description["Time to Empty"]),
                   minutes > 0,
                   minutes < 65535 {
                    reportedSecondsRemaining = TimeInterval(minutes * 60)
                }
            }
        }

        let rawEstimate = IOPSGetTimeRemainingEstimate()
        let secondsRemaining: TimeInterval?
        if let reportedSecondsRemaining {
            secondsRemaining = reportedSecondsRemaining
        } else if rawEstimate > 0 {
            secondsRemaining = rawEstimate
        } else {
            secondsRemaining = nil
        }

        let hardware = batteryHardwareSnapshot(isOnAC: isOnAC, isCharging: isCharging)
        return BatterySnapshot(
            chargePercent: chargePercent,
            secondsRemaining: secondsRemaining,
            isCharging: isCharging,
            isOnAC: isOnAC,
            temperatureCelsius: hardware.physicalTemperature,
            batteryPowerWatts: hardware.batteryPowerWatts,
            adapterInputWatts: hardware.adapterInputWatts,
            adapterWatts: hardware.adapterWatts
        )
    }

    private func fallbackMemoryPressureSnapshot() -> MemoryPressureSnapshot {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics64(host, HOST_VM_INFO64, reboundPointer, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return MemoryPressureSnapshot(pressurePercent: 0, freeLevelPercent: nil)
        }

        var pageSize: vm_size_t = 0
        host_page_size(host, &pageSize)
        let bytesPerPage = UInt64(pageSize)

        let appBackedPages = UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count)
        let usedBytes = appBackedPages * bytesPerPage
        let pressure = Double(min(usedBytes, ProcessInfo.processInfo.physicalMemory)) / Double(ProcessInfo.processInfo.physicalMemory)

        return MemoryPressureSnapshot(pressurePercent: Int((pressure * 100).rounded()), freeLevelPercent: nil)
    }

    func networkSnapshot() -> NetworkSnapshot {
        let current = readNetworkCounters()
        defer { previousNetwork = current }

        guard let previousNetwork else {
            return NetworkSnapshot(downBytesPerSecond: 0, upBytesPerSecond: 0)
        }

        let elapsed = current.timestamp.timeIntervalSince(previousNetwork.timestamp)
        guard elapsed > 0 else {
            return NetworkSnapshot(downBytesPerSecond: 0, upBytesPerSecond: 0)
        }

        let moved = current.bytes(since: previousNetwork)
        return NetworkSnapshot(
            downBytesPerSecond: UInt64(Double(moved.received) / elapsed),
            upBytesPerSecond: UInt64(Double(moved.sent) / elapsed)
        )
    }

    private func readCPUSample() -> CPUSample? {
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics(host, HOST_CPU_LOAD_INFO, reboundPointer, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return nil
        }

        let user = Double(load.cpu_ticks.0)
        let system = Double(load.cpu_ticks.1)
        let idle = Double(load.cpu_ticks.2)
        let nice = Double(load.cpu_ticks.3)
        let total = user + system + idle + nice

        return CPUSample(busyTicks: total - idle, totalTicks: total)
    }

    private func readNetworkCounters() -> NetworkCounters {
        var interfaces: [String: NetworkCounters.Interface] = [:]
        var interfaceAddresses: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&interfaceAddresses) == 0, let firstAddress = interfaceAddresses else {
            return NetworkCounters(interfaces: [:], timestamp: Date())
        }

        defer { freeifaddrs(interfaceAddresses) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let interface = current.pointee
            guard let address = interface.ifa_addr, Int32(address.pointee.sa_family) == AF_LINK else {
                continue
            }

            let flags = Int32(interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else {
                continue
            }

            let name = String(cString: interface.ifa_name)
            guard isInternetFacingInterface(name) else {
                continue
            }

            guard let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else {
                continue
            }

            interfaces[name] = NetworkCounters.Interface(receivedBytes: data.ifi_ibytes, sentBytes: data.ifi_obytes)
        }

        return NetworkCounters(interfaces: interfaces, timestamp: Date())
    }

    private func readDiskCounters() -> DiskCounters {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator)
        guard result == KERN_SUCCESS else {
            return DiskCounters(driveID: 0, readBytes: 0, writtenBytes: 0, timestamp: Date())
        }

        defer { IOObjectRelease(iterator) }

        var bestReadBytes: UInt64 = 0
        var bestWrittenBytes: UInt64 = 0
        var bestTotalBytes: UInt64 = 0
        var bestDriveID: UInt64 = 0

        while true {
            let service = IOIteratorNext(iterator)
            if service == IO_OBJECT_NULL {
                break
            }

            defer { IOObjectRelease(service) }

            guard
                let unmanagedStats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0),
                let stats = unmanagedStats.takeRetainedValue() as? [String: Any],
                let readBytes = uint64Value(stats["Bytes (Read)"]),
                let writtenBytes = uint64Value(stats["Bytes (Write)"])
            else {
                continue
            }

            let totalBytes = readBytes + writtenBytes
            if totalBytes > bestTotalBytes {
                bestReadBytes = readBytes
                bestWrittenBytes = writtenBytes
                bestTotalBytes = totalBytes
                bestDriveID = 0
                IORegistryEntryGetRegistryEntryID(service, &bestDriveID)
            }
        }

        return DiskCounters(driveID: bestDriveID, readBytes: bestReadBytes, writtenBytes: bestWrittenBytes, timestamp: Date())
    }

    private func batteryHardwareSnapshot(isOnAC: Bool, isCharging: Bool) -> (physicalTemperature: Double?, batteryPowerWatts: Double?, adapterInputWatts: Double?, adapterWatts: Double?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            return (batteryTemperatureFromSMC(), nil, nil, nil)
        }

        defer { IOObjectRelease(service) }

        return (
            physicalTemperature: batteryTemperatureFromSMC() ?? batteryTemperature(service: service, key: "Temperature"),
            batteryPowerWatts: batteryPowerWatts(service: service, isOnAC: isOnAC, isCharging: isCharging),
            adapterInputWatts: adapterInputWatts(service: service),
            adapterWatts: adapterWatts(service: service)
        )
    }

    /// The warmest battery sensor. Newer macOS versions no longer publish the
    /// battery driver's own temperature where `batteryTemperature` looks.
    private func batteryTemperatureFromSMC() -> Double? {
        ["TB0T", "TB1T", "TB2T"]
            .map { key in key.withCString { ResourceBarSMCTemperature($0) } }
            .filter { $0 > 0 && $0 < 100 }
            .max()
    }

    private func batteryTemperature(service: io_object_t, key: String) -> Double? {
        guard let number = registryProperty(service: service, key: key) as? NSNumber else {
            return nil
        }

        return number.doubleValue / 10 - 273.15
    }

    private func batteryPowerWatts(service: io_object_t, isOnAC: Bool, isCharging: Bool) -> Double? {
        if let telemetry = registryProperty(service: service, key: "PowerTelemetryData") as? [String: Any],
           let milliwatts = signedDoubleValue(telemetry["BatteryPower"]),
           abs(milliwatts) > 0 {
            let watts = abs(milliwatts) / 1000
            if isCharging {
                return watts
            }

            if !isOnAC {
                return -watts
            }

            return milliwatts / 1000
        }

        let voltageMillivolts = doubleValue(registryProperty(service: service, key: "Voltage"))
            ?? doubleValue(registryProperty(service: service, key: "AppleRawBatteryVoltage"))
        let amperageMilliamps = signedDoubleValue(registryProperty(service: service, key: "InstantAmperage"))
            ?? signedDoubleValue(registryProperty(service: service, key: "Amperage"))

        guard
            let voltageMillivolts,
            let amperageMilliamps,
            voltageMillivolts > 0,
            abs(amperageMilliamps) > 0
        else {
            return nil
        }

        return voltageMillivolts * amperageMilliamps / 1_000_000
    }

    private func adapterInputWatts(service: io_object_t) -> Double? {
        guard let telemetry = registryProperty(service: service, key: "PowerTelemetryData") as? [String: Any] else {
            return nil
        }

        if let milliwatts = signedDoubleValue(telemetry["SystemPowerIn"]), milliwatts >= 0 {
            return milliwatts / 1000
        }

        guard
            let voltageMillivolts = signedDoubleValue(telemetry["SystemVoltageIn"]),
            let currentMilliamps = signedDoubleValue(telemetry["SystemCurrentIn"]),
            voltageMillivolts >= 0,
            currentMilliamps >= 0
        else {
            return nil
        }

        return voltageMillivolts * currentMilliamps / 1_000_000
    }

    private func adapterWatts(service: io_object_t) -> Double? {
        if let details = registryProperty(service: service, key: "AdapterDetails") as? [String: Any],
           let watts = watts(fromAdapterDetails: details) {
            return watts
        }

        if let rawDetails = registryProperty(service: service, key: "AppleRawAdapterDetails") as? [[String: Any]] {
            for details in rawDetails {
                if let watts = watts(fromAdapterDetails: details) {
                    return watts
                }
            }
        }

        return nil
    }

    private func watts(fromAdapterDetails details: [String: Any]) -> Double? {
        if let watts = doubleValue(details["Watts"]), watts > 0 {
            return watts
        }

        guard
            let voltageMillivolts = doubleValue(details["AdapterVoltage"]),
            let currentMilliamps = doubleValue(details["Current"]),
            voltageMillivolts > 0,
            currentMilliamps > 0
        else {
            return nil
        }

        return voltageMillivolts * currentMilliamps / 1_000_000
    }

    private func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }

        return value as? Int
    }

    private func boolValue(_ value: Any?) -> Bool {
        if let number = value as? NSNumber {
            return number.boolValue
        }

        return (value as? Bool) ?? false
    }

    private func uint64Value(_ value: Any?) -> UInt64? {
        if let number = value as? NSNumber {
            return number.uint64Value
        }

        return value as? UInt64
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }

        if let value = value as? Double {
            return value
        }

        if let value = value as? Int {
            return Double(value)
        }

        if let value = value as? UInt64 {
            return Double(value)
        }

        return nil
    }

    private func signedDoubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            let unsignedValue = number.uint64Value
            if unsignedValue > UInt64(Int64.max) {
                return Double(Int64(bitPattern: unsignedValue))
            }

            return number.doubleValue
        }

        if let value = value as? UInt64 {
            return Double(Int64(bitPattern: value))
        }

        if let value = value as? Int64 {
            return Double(value)
        }

        if let value = value as? Int {
            return Double(value)
        }

        if let value = value as? Double {
            return value
        }

        return nil
    }

    private func registryProperty(service: io_object_t, key: String) -> Any? {
        guard let unmanagedValue = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }

        return unmanagedValue.takeRetainedValue()
    }

    private func isInternetFacingInterface(_ name: String) -> Bool {
        let ignoredPrefixes = [
            "awdl",
            "bridge",
            "gif",
            "llw",
            "lo",
            "p2p",
            "stf",
            "utun"
        ]

        return !ignoredPrefixes.contains { name.hasPrefix($0) }
    }
}
