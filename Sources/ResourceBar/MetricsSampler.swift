import Foundation

struct MetricsSnapshot {
    var cpuUsage: Double = 0
    var network = NetworkSnapshot(downBytesPerSecond: 0, upBytesPerSecond: 0)
    var disk = DiskSnapshot(readBytesPerSecond: 0, writeBytesPerSecond: 0)
    var memory = MemoryPressureSnapshot(pressurePercent: 0, freeLevelPercent: nil)
    var processorTemperature = ProcessorTemperatureSnapshot(celsius: nil, sensorCount: 0)
    var fan = FanSnapshot(rpms: [])
    var battery = BatterySnapshot(
        chargePercent: nil,
        secondsRemaining: nil,
        isCharging: false,
        isOnAC: false,
        temperatureCelsius: nil,
        batteryPowerWatts: nil,
        adapterInputWatts: nil,
        adapterWatts: nil
    )
}

/// Reads every metric on a private serial queue, so slow sensor reads never
/// block the menu bar. All mutable state except `isSampling` belongs to that queue.
final class MetricsSampler {
    private let queue = DispatchQueue(label: "local.resourcebar.sampler", qos: .utility)
    private let monitor = SystemMonitor()
    private let processes = ProcessMonitor()

    private var snapshot = MetricsSnapshot()
    private var livePower = PowerSmoother()
    private var lastLiveSample: TimeInterval?
    private var lastSensorSample: TimeInterval?
    private var lastBatterySample: TimeInterval?

    // Main thread only.
    private var isSampling = false

    /// Call on the main thread; `completion` runs on the main thread. Timer
    /// ticks are dropped while a sample is running, forced refreshes are not.
    func sample(preset: RefreshPreset, force: Bool, completion: @escaping (MetricsSnapshot) -> Void) {
        guard force || !isSampling else {
            return
        }

        isSampling = true
        queue.async { [self] in
            let result = readMetrics(preset: preset, force: force)
            DispatchQueue.main.async {
                self.isSampling = false
                completion(result)
            }
        }
    }

    /// Measures per-app usage. The first call after `resetApps` only sets the
    /// baseline and completes with nil.
    func sampleApps(completion: @escaping ([AppUsage]?) -> Void) {
        queue.async { [processes] in
            let apps = processes.sample()
            DispatchQueue.main.async {
                completion(apps)
            }
        }
    }

    func resetApps() {
        queue.async { [processes] in
            processes.reset()
        }
    }

    private func readMetrics(preset: RefreshPreset, force: Bool) -> MetricsSnapshot {
        let now = ProcessInfo.processInfo.systemUptime

        // CPU, network and disk are rates between two samples. A forced refresh
        // right after a tick would measure too short a span to mean anything.
        if lastLiveSample.map({ now - $0 >= 0.25 }) ?? true {
            snapshot.cpuUsage = monitor.cpuUsage()
            snapshot.network = monitor.networkSnapshot()
            snapshot.disk = monitor.diskSnapshot()
            lastLiveSample = now
        }

        if force || isDue(lastBatterySample, every: preset.batteryInterval, preset: preset, now: now) {
            snapshot.battery = monitor.batterySnapshot()
            lastBatterySample = now
        }

        if force || isDue(lastSensorSample, every: preset.sensorInterval, preset: preset, now: now) {
            snapshot.memory = monitor.memoryPressureSnapshot()
            snapshot.processorTemperature = monitor.processorTemperatureSnapshot()
            snapshot.fan = monitor.fanSnapshot()
            livePower.add(monitor.liveBatteryPowerWatts(), isOnAC: snapshot.battery.isOnAC, at: now)
            lastSensorSample = now
        }

        var result = snapshot
        // Without the live sensor, keep the battery driver's once-a-minute value.
        if let watts = livePower.watts {
            result.battery.batteryPowerWatts = watts
        }
        return result
    }

    // Half a tick of slack, so a timer that fires slightly early does not push
    // a reading back a whole tick.
    private func isDue(_ last: TimeInterval?, every interval: TimeInterval, preset: RefreshPreset, now: TimeInterval) -> Bool {
        guard let last else {
            return true
        }
        return now - last >= interval - preset.liveInterval / 2
    }
}

/// Exponential smoothing that weights each reading by the time since the last
/// one, so every refresh speed settles at the same rate.
struct PowerSmoother {
    private static let timeConstant: TimeInterval = 3

    private(set) var watts: Double?
    private var lastTime: TimeInterval = 0
    private var lastIsOnAC = false

    mutating func add(_ reading: Double?, isOnAC: Bool, at time: TimeInterval) {
        guard let reading else {
            watts = nil
            return
        }

        // Plugging in or unplugging is a real step, so do not blend across it.
        if let previous = watts, isOnAC == lastIsOnAC {
            let weight = 1 - exp(-max(0, time - lastTime) / Self.timeConstant)
            watts = previous + (reading - previous) * weight
        } else {
            watts = reading
        }

        lastTime = time
        lastIsOnAC = isOnAC
    }
}
