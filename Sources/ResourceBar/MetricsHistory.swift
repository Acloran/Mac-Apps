import Foundation

struct HistoryPoint {
    let time: TimeInterval
    let cpu: Double
    let memory: Double
    let temperature: Double?
    /// Positive while the battery drains, negative while it charges.
    let drainWatts: Double?
    let download: Double
    let upload: Double
    let diskRead: Double
    let diskWrite: Double

    init(_ snapshot: MetricsSnapshot, time: TimeInterval) {
        self.time = time
        cpu = snapshot.cpuUsage
        memory = snapshot.memory.pressure
        temperature = snapshot.processorTemperature.celsius
        drainWatts = snapshot.battery.batteryPowerWatts.map { -$0 }
        download = Double(snapshot.network.downBytesPerSecond)
        upload = Double(snapshot.network.upBytesPerSecond)
        diskRead = Double(snapshot.disk.readBytesPerSecond)
        diskWrite = Double(snapshot.disk.writeBytesPerSecond)
    }
}

/// The last ten minutes of readings, kept in memory only.
struct MetricsHistory {
    static let span: TimeInterval = 600

    private(set) var points: [HistoryPoint] = []

    mutating func add(_ snapshot: MetricsSnapshot, at time: TimeInterval) {
        points.append(HistoryPoint(snapshot, time: time))
        // Keep one point past the edge, so lines reach the left side.
        if let firstVisible = points.firstIndex(where: { $0.time >= time - Self.span }), firstVisible > 1 {
            points.removeFirst(firstVisible - 1)
        }
    }
}
