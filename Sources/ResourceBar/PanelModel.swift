import AppKit

enum AppSort: String, CaseIterable {
    case cpu = "CPU"
    case energy = "Energy"
    case memory = "Memory"
}

/// What the panel shows. Only updated while the panel is open. Main thread only.
final class PanelModel: ObservableObject {
    @Published var snapshot = MetricsSnapshot()
    @Published var history = MetricsHistory()
    /// Nil until the first measurement is ready.
    @Published var apps: [AppUsage]?
    @Published var appSort = AppSort.cpu
    @Published var displayMode = DisplayMode.full
    @Published var refreshPreset = RefreshPreset.balanced
    @Published var opensAtLogin = false
    @Published var errorMessage: String?

    var showSettings: (NSView) -> Void = { _ in }
    var setDisplayMode: (DisplayMode) -> Void = { _ in }
    var setHistoryLength: (HistoryLength) -> Void = { _ in }
    var setRefreshPreset: (RefreshPreset) -> Void = { _ in }
    var setOpensAtLogin: (Bool) -> Void = { _ in }
    var openActivityMonitor: () -> Void = {}
    var quit: () -> Void = {}

    var topApps: [AppUsage]? {
        apps.map { apps in
            let sorted = apps.sorted {
                switch appSort {
                case .cpu:
                    return ($0.cpuPercent, $0.memoryBytes) > ($1.cpuPercent, $1.memoryBytes)
                case .energy:
                    return ($0.watts ?? 0, $0.cpuPercent) > ($1.watts ?? 0, $1.cpuPercent)
                case .memory:
                    return $0.memoryBytes > $1.memoryBytes
                }
            }
            return Array(sorted.prefix(5))
        }
    }
}
