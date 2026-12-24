import AppKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: PanelModel

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: columns, spacing: 8) {
                cpuCard
                memoryCard
                if model.snapshot.battery.chargePercent != nil {
                    batteryCard
                }
                temperatureCard
                networkCard
                diskCard
            }

            TopAppsView(model: model)

            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(12)
        .frame(width: 360)
    }

    // MARK: Cards

    private var cpuCard: some View {
        MetricCard(
            title: "CPU",
            symbol: "cpu",
            points: model.points,
            series: [ChartSeries(name: "CPU", value: \.cpu, level: MetricLevel.cpu) { MetricFormatter.percent($0) }],
            range: { _ in 0...1 },
            caption: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
            warning: PanelText.warning(MetricLevel.cpu(model.snapshot.cpuUsage), "Busy", "Very busy")
        )
    }

    private var memoryCard: some View {
        let memory = model.snapshot.memory
        return MetricCard(
            title: "Memory pressure",
            symbol: "memorychip",
            points: model.points,
            series: [ChartSeries(name: "Memory pressure", value: \.memory, level: MetricLevel.memory) { MetricFormatter.percent($0) }],
            range: { _ in 0...1 },
            caption: "\(100 - memory.pressurePercent)% available",
            warning: PanelText.warning(MetricLevel.memory(memory.pressure), "High", "Very high")
        )
    }

    private var batteryCard: some View {
        let battery = model.snapshot.battery
        let isSupplementing = battery.isOnAC && (battery.batteryPowerWatts ?? 0) < -0.25
        return MetricCard(
            title: "Battery \(battery.chargePercent.map { "\($0)%" } ?? "")",
            symbol: battery.isOnAC ? "battery.100.bolt" : "battery.75",
            points: model.points,
            series: [ChartSeries(name: "Battery power", value: \.drainWatts) {
                MetricFormatter.watts(abs($0)) + ($0 < -0.25 ? " in" : $0 > 0.25 ? " out" : "")
            }],
            range: { values in min(0, values.min() ?? 0)...max(10, values.max() ?? 0) },
            caption: PanelText.battery(battery),
            warning: isSupplementing ? "Draining on adapter" : nil
        )
    }

    private var temperatureCard: some View {
        let thermalState = ProcessInfo.processInfo.thermalState
        let celsius = model.snapshot.processorTemperature.celsius
        var warning = celsius.flatMap { PanelText.warning(MetricLevel.temperature($0), "Hot", "Very hot") }
        if thermalState == .serious || thermalState == .critical {
            warning = "Slowed by heat"
        }

        return MetricCard(
            title: "CPU temperature",
            symbol: "thermometer.medium",
            points: model.points,
            series: [ChartSeries(name: "CPU temperature", value: \.temperature, level: MetricLevel.temperature) { PanelText.temperature($0) }],
            range: { _ in 20...110 },
            caption: PanelText.cooling(battery: model.snapshot.battery, fan: model.snapshot.fan),
            warning: warning
        )
    }

    private var networkCard: some View {
        MetricCard(
            title: "Network",
            symbol: "network",
            points: model.points,
            series: [
                ChartSeries(name: "Down", color: MetricColor.download, value: \.download, format: PanelText.rate),
                ChartSeries(name: "Up", color: MetricColor.upload, value: \.upload, format: PanelText.rate)
            ],
            range: { values in 0...max(102_400, values.max() ?? 0) }
        )
    }

    private var diskCard: some View {
        MetricCard(
            title: "SSD",
            symbol: "internaldrive",
            points: model.points,
            series: [
                ChartSeries(name: "Read", color: MetricColor.diskRead, value: \.diskRead, format: PanelText.rate),
                ChartSeries(name: "Write", color: MetricColor.diskWrite, value: \.diskWrite, format: PanelText.rate)
            ],
            range: { values in 0...max(1_048_576, values.max() ?? 0) }
        )
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Text("Graphs show the last 10 minutes")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: model.openActivityMonitor) {
                Image(systemName: "waveform.path.ecg")
            }
            .buttonStyle(.borderless)
            .help("Open Activity Monitor")
            .accessibilityLabel("Open Activity Monitor")

            Menu {
                Picker("Menu Bar", selection: Binding(get: { model.displayMode }, set: { model.setDisplayMode($0) })) {
                    ForEach(DisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                Picker("Refresh Speed", selection: Binding(get: { model.refreshPreset }, set: { model.setRefreshPreset($0) })) {
                    ForEach(RefreshPreset.allCases, id: \.self) { Text("\($0.title) (\($0.detail))").tag($0) }
                }
                .pickerStyle(.menu)
                Toggle("Open at Login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                Divider()
                Button("Quit ResourceBar", action: model.quit)
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Settings")
            .accessibilityLabel("Settings")
        }
    }
}

// MARK: - Metric card

struct ChartSeries {
    let name: String
    let color: Color
    let value: (HistoryPoint) -> Double?
    let level: (Double) -> MetricLevel
    let format: (Double) -> String

    /// Readings without a color of their own in the menu bar are drawn in gray.
    init(
        name: String,
        color: NSColor = .systemGray,
        value: @escaping (HistoryPoint) -> Double?,
        level: @escaping (Double) -> MetricLevel = { _ in .normal },
        format: @escaping (Double) -> String
    ) {
        self.name = name
        self.color = Color(nsColor: color)
        self.value = value
        self.level = level
        self.format = format
    }

    func textColor(at point: HistoryPoint?) -> Color {
        point.flatMap(value).flatMap { level($0).color }.map { Color(nsColor: $0) } ?? .primary
    }
}

/// One reading with its recent history. Pointing at the graph shows the values
/// at that moment instead of the current ones.
private struct MetricCard: View {
    let title: String
    let symbol: String
    let points: [HistoryPoint]
    let series: [ChartSeries]
    let range: ([Double]) -> ClosedRange<Double>
    var caption = ""
    var warning: String?

    @State private var hoveredTime: TimeInterval?

    private var hoveredPoint: HistoryPoint? {
        guard let hoveredTime else {
            return nil
        }
        return points.min { abs($0.time - hoveredTime) < abs($1.time - hoveredTime) }
    }

    var body: some View {
        let hovered = hoveredPoint
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .frame(width: 14)
                Text(title)
                Spacer(minLength: 0)
                if let hovered, series.count > 1 {
                    Text(age(of: hovered))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            readings(at: hovered)
                .frame(height: 38, alignment: .topLeading)

            HistoryChart(points: points, series: series, range: range, hoveredTime: $hoveredTime, hoveredPoint: hovered)
                .frame(height: 32)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func readings(at hovered: HistoryPoint?) -> some View {
        let point = hovered ?? points.last
        if series.count == 1 {
            VStack(alignment: .leading, spacing: 1) {
                Text(text(series[0], at: point))
                    .font(.system(size: 19, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(series[0].textColor(at: point))
                if let hovered {
                    Text(age(of: hovered)).font(.caption).foregroundStyle(.secondary)
                } else if let warning {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(warningColor(at: point))
                        Text(warning)
                    }
                    .font(.caption)
                } else {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        } else {
            VStack(spacing: 3) {
                ForEach(Array(series.enumerated()), id: \.element.name) { index, item in
                    HStack(spacing: 5) {
                        // Matches the graph: the first series is filled, the
                        // second is only a line, so color is not the only cue.
                        RoundedRectangle(cornerRadius: index == 0 ? 2 : 1)
                            .fill(item.color)
                            .frame(width: 8, height: index == 0 ? 8 : 2)
                        Text(item.name).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(text(item, at: point)).fontWeight(.medium).monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func warningColor(at point: HistoryPoint?) -> Color {
        let color = series[0].textColor(at: point)
        return color == .primary ? Color(nsColor: .systemOrange) : color
    }

    private func text(_ series: ChartSeries, at point: HistoryPoint?) -> String {
        point.flatMap(series.value).map(series.format) ?? "–"
    }

    private func age(of point: HistoryPoint) -> String {
        PanelText.age((points.last?.time ?? point.time) - point.time)
    }
}

private struct HistoryChart: View {
    let points: [HistoryPoint]
    let series: [ChartSeries]
    let range: ([Double]) -> ClosedRange<Double>
    @Binding var hoveredTime: TimeInterval?
    let hoveredPoint: HistoryPoint?

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                draw(in: context, size: size)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    let end = points.last?.time ?? 0
                    let fraction = location.x / max(1, geometry.size.width)
                    hoveredTime = end - MetricsHistory.span * (1 - fraction)
                case .ended:
                    hoveredTime = nil
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        guard let end = points.last?.time else {
            return
        }

        let bounds = range(points.flatMap { point in series.compactMap { $0.value(point) } })
        let inset: CGFloat = 2
        func position(_ point: HistoryPoint, _ value: Double) -> CGPoint {
            let x = size.width * (1 - (end - point.time) / MetricsHistory.span)
            let clamped = min(max(value, bounds.lowerBound), bounds.upperBound)
            let fraction = (clamped - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound)
            return CGPoint(x: x, y: size.height - inset - fraction * (size.height - 2 * inset))
        }

        // Zero, or the bottom of the scale when zero is off it.
        let baseline = min(max(0, bounds.lowerBound), bounds.upperBound)
        let baselineY = position(points[0], baseline).y
        var axis = Path()
        axis.move(to: CGPoint(x: 0, y: baselineY))
        axis.addLine(to: CGPoint(x: size.width, y: baselineY))
        context.stroke(axis, with: .color(.primary.opacity(0.15)), lineWidth: 1)

        for (index, item) in series.enumerated() {
            let positions = points.compactMap { point in item.value(point).map { position(point, $0) } }
            guard let first = positions.first, let last = positions.last else {
                continue
            }

            var line = Path()
            line.addLines(positions)
            if index == 0 {
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: baselineY))
                area.addLine(to: CGPoint(x: first.x, y: baselineY))
                area.closeSubpath()
                context.fill(area, with: .color(item.color.opacity(0.2)))
            }
            context.stroke(line, with: .color(item.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }

        if let hoveredPoint {
            let x = position(hoveredPoint, 0).x
            var rule = Path()
            rule.move(to: CGPoint(x: x, y: 0))
            rule.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(rule, with: .color(.primary.opacity(0.4)), lineWidth: 1)
            for item in series {
                guard let value = item.value(hoveredPoint) else {
                    continue
                }
                let center = position(hoveredPoint, value)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)), with: .color(item.color))
            }
        }
    }
}

// MARK: - Top apps

private struct TopAppsView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Top apps").font(.headline)
                Spacer()
                Picker("Sort by", selection: $model.appSort) {
                    ForEach(AppSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .fixedSize()
            }

            // Always five rows tall, so the panel never changes size.
            VStack(spacing: 0) {
                if let apps = model.topApps {
                    ForEach(apps) { AppRow(app: $0, sort: model.appSort) }
                } else {
                    Text("Measuring…").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: AppRow.height * 5, alignment: .top)

            Text("100% is one full core. Excludes macOS system processes.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AppRow: View {
    static let height: CGFloat = 24

    let app: AppUsage
    let sort: AppSort

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: AppIcons.icon(for: app.path))
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(app.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(String(format: "%.1f%%", app.cpuPercent))
                .foregroundStyle(sort == .cpu ? .primary : .secondary)
                .frame(width: 56, alignment: .trailing)
            Text(MetricFormatter.bytes(app.memoryBytes))
                .foregroundStyle(sort == .memory ? .primary : .secondary)
                .frame(width: 62, alignment: .trailing)
        }
        .font(.callout)
        .monospacedDigit()
        .frame(height: Self.height)
        .accessibilityElement(children: .combine)
    }
}

private enum AppIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}

// MARK: - Text

enum PanelText {
    static func warning(_ level: MetricLevel, _ warning: String, _ critical: String) -> String? {
        switch level {
        case .normal:
            return nil
        case .warning:
            return warning
        case .critical:
            return critical
        }
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        MetricFormatter.rate(UInt64(max(0, bytesPerSecond)))
    }

    static func temperature(_ celsius: Double) -> String {
        String(format: "%.0f°C", celsius)
    }

    static func age(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<1:
            return "Now"
        case ..<60:
            return "\(Int(seconds)) sec ago"
        default:
            return "\(Int(seconds / 60)) min ago"
        }
    }

    static func battery(_ battery: BatterySnapshot) -> String {
        if battery.isOnAC {
            let adapter = battery.adapterWatts.map { String(format: " · %.0f W adapter", $0) } ?? ""
            return (battery.isCharging ? "Charging" : "Plugged in") + adapter
        }
        guard let seconds = battery.secondsRemaining else {
            return "Estimating time left"
        }
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m left" : "\(minutes)m left"
    }

    static func cooling(battery: BatterySnapshot, fan: FanSnapshot) -> String {
        var parts: [String] = []
        if let celsius = battery.temperatureCelsius {
            parts.append("Battery \(temperature(celsius))")
        }
        if let rpm = fan.maxRPM {
            parts.append(rpm < 1 ? "Fans off" : "Fans \(Int(rpm.rounded())) RPM")
        }
        return parts.joined(separator: " · ")
    }
}
