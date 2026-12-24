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

/// How far back the graphs go.
enum HistoryLength: Int, CaseIterable {
    case fiveMinutes = 5
    case tenMinutes = 10
    case thirtyMinutes = 30
    case oneHour = 60

    var title: String {
        self == .oneHour ? "1 Hour" : "\(rawValue) Minutes"
    }

    var seconds: TimeInterval {
        TimeInterval(rawValue * 60)
    }
}

/// Recent readings, kept in memory only.
struct MetricsHistory {
    var length = HistoryLength.tenMinutes {
        didSet { trim() }
    }

    private(set) var points: [HistoryPoint] = []

    /// The time the graphs cover: as much as there is, so they fill the card soon
    /// after launch, up to the chosen length.
    var visibleSpan: TimeInterval {
        guard let first = points.first, let last = points.last else {
            return length.seconds
        }
        return min(max(last.time - first.time, 30), length.seconds)
    }

    mutating func add(_ snapshot: MetricsSnapshot, at time: TimeInterval) {
        points.append(HistoryPoint(snapshot, time: time))
        trim()
    }

    private mutating func trim() {
        guard let end = points.last?.time else {
            return
        }
        // Keep one point past the edge, so lines reach the left side.
        if let firstVisible = points.firstIndex(where: { $0.time >= end - length.seconds }), firstVisible > 1 {
            points.removeFirst(firstVisible - 1)
        }
    }
}
