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
            history: model.history,
            series: [ChartSeries(name: "CPU", color: MetricColor.cpu, value: \.cpu, level: MetricLevel.cpu) { MetricFormatter.percent($0) }],
            scale: ChartScale(minimumSpan: 0.05),
            caption: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
            warning: PanelText.warning(MetricLevel.cpu(model.snapshot.cpuUsage), "Busy", "Very busy"),
            extentText: PanelText.percentExtent
        )
    }

    private var memoryCard: some View {
        let memory = model.snapshot.memory
        return MetricCard(
            title: "Memory",
            symbol: "memorychip",
            history: model.history,
            series: [ChartSeries(name: "Memory pressure", color: MetricColor.memory, value: \.memory, level: MetricLevel.memory) { MetricFormatter.percent($0) }],
            scale: ChartScale(minimumSpan: 0.05),
            caption: "Pressure · \(100 - memory.pressurePercent)% available",
            warning: PanelText.warning(MetricLevel.memory(memory.pressure), "High", "Very high"),
            extentText: PanelText.percentExtent
        )
    }

    private var batteryCard: some View {
        let battery = model.snapshot.battery
        let isSupplementing = battery.isOnAC && (battery.batteryPowerWatts ?? 0) < -0.25
        return MetricCard(
            title: "Battery \(battery.chargePercent.map { "\($0)%" } ?? "")",
            symbol: battery.isOnAC ? "battery.100.bolt" : "battery.75",
            history: model.history,
            series: [ChartSeries(name: "Battery power", color: MetricColor.battery, value: \.drainWatts) {
                MetricFormatter.watts(abs($0)) + ($0 < -0.25 ? " in" : $0 > 0.25 ? " out" : "")
            }],
            scale: ChartScale(minimumSpan: 2),
            caption: PanelText.battery(battery),
            warning: isSupplementing ? "Draining on adapter" : nil,
            extentText: PanelText.wattsExtent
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
            title: "Temperature",
            symbol: "thermometer.medium",
            history: model.history,
            series: [ChartSeries(name: "CPU temperature", color: MetricColor.temperature, value: \.temperature, level: MetricLevel.temperature) { PanelText.temperature($0) }],
            scale: ChartScale(minimumSpan: 5),
            caption: PanelText.cooling(battery: model.snapshot.battery, fan: model.snapshot.fan),
            warning: warning,
            extentText: PanelText.temperatureExtent
        )
    }

    private var networkCard: some View {
        MetricCard(
            title: "Network",
            symbol: "network",
            history: model.history,
            series: [
                ChartSeries(name: "Down", color: MetricColor.download, value: \.download, format: PanelText.rate),
                ChartSeries(name: "Up", color: MetricColor.upload, value: \.upload, format: PanelText.rate)
            ],
            scale: ChartScale(minimumSpan: 10_240, startsAtZero: true)
        )
    }

    private var diskCard: some View {
        MetricCard(
            title: "SSD",
            symbol: "internaldrive",
            history: model.history,
            series: [
                ChartSeries(name: "Read", color: MetricColor.diskRead, value: \.diskRead, format: PanelText.rate),
                ChartSeries(name: "Write", color: MetricColor.diskWrite, value: \.diskWrite, format: PanelText.rate)
            ],
            scale: ChartScale(minimumSpan: 102_400, startsAtZero: true)
        )
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            PanelButton(title: "Activity Monitor", symbol: "waveform.path.ecg") { _ in model.openActivityMonitor() }
            PanelButton(title: "Settings", symbol: "gearshape", opensMenu: true) { model.showSettings($0) }
        }
        .frame(height: 30)
    }
}

// MARK: - Metric card

struct ChartSeries {
    let name: String
    let color: Color
    let value: (HistoryPoint) -> Double?
    let level: (Double) -> MetricLevel
    let format: (Double) -> String

    init(
        name: String,
        color: NSColor,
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

/// Fits a graph to its own data, with a little room above and below.
struct ChartScale {
    /// The smallest range to show, so tiny wobbles do not look like big swings.
    let minimumSpan: Double
    var startsAtZero = false

    func range(for values: [Double]) -> ClosedRange<Double> {
        let low = startsAtZero ? 0 : values.min() ?? 0
        let high = max(values.max() ?? low, low)
        let span = max(high - low, minimumSpan)
        if startsAtZero {
            return 0...(span * 1.08)
        }
        let middle = (low + high) / 2
        return (middle - span * 0.58)...(middle + span * 0.58)
    }
}

/// One reading with its recent history. Pointing at the graph shows the values
/// at that moment instead of the current ones.
private struct MetricCard: View {
    let title: String
    let symbol: String
    let history: MetricsHistory
    let series: [ChartSeries]
    let scale: ChartScale
    var caption = ""
    var warning: String?
    var extentText: ((Double, Double) -> String)?

    @State private var hoveredTime: TimeInterval?

    private var points: [HistoryPoint] { history.points }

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
                    .foregroundStyle(series[0].color)
                    .frame(width: 14)
                Text(title)
                Spacer(minLength: 0)
                if let hovered, series.count > 1 {
                    Text(age(of: hovered))
                } else if let extent {
                    // The graph has no axis, so this gives its scale.
                    Text(extent).monospacedDigit().help("Lowest and highest in this graph")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            readings(at: hovered)
                .frame(height: 38, alignment: .topLeading)

            HistoryChart(history: history, series: series, scale: scale, hoveredTime: $hoveredTime, hoveredPoint: hovered)
                .frame(height: 32)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardFill))
        .accessibilityElement(children: .combine)
    }

    private var cardFill: LinearGradient {
        LinearGradient(
            colors: [series[0].color.opacity(0.2), series[0].color.opacity(0.07)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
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

    /// The lowest and highest values shown, or just the peak for rates.
    private var extent: String? {
        let values = points.flatMap { point in series.compactMap { $0.value(point) } }
        guard let low = values.min(), let high = values.max() else {
            return nil
        }
        return scale.startsAtZero ? "max " + series[0].format(high) : extentText?(low, high)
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
    let history: MetricsHistory
    let series: [ChartSeries]
    let scale: ChartScale
    @Binding var hoveredTime: TimeInterval?
    let hoveredPoint: HistoryPoint?

    private var points: [HistoryPoint] { history.points }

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
                    hoveredTime = end - history.visibleSpan * (1 - fraction)
                case .ended:
                    hoveredTime = nil
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Keeps the highest and lowest point of each half-point column. An hour of
    /// readings has far more points than the graph has pixels, and this keeps
    /// every spike visible without drawing them all.
    static func thinned(_ positions: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        var index = 0
        while index < positions.count {
            let column = (positions[index].x * 2).rounded(.down)
            var low = index
            var high = index
            var next = index + 1
            while next < positions.count, (positions[next].x * 2).rounded(.down) == column {
                if positions[next].y < positions[low].y { low = next }
                if positions[next].y > positions[high].y { high = next }
                next += 1
            }
            // First and last keep the line joined to its neighbors and its ends.
            for kept in Set([index, low, high, next - 1]).sorted() {
                result.append(positions[kept])
            }
            index = next
        }
        return result
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        guard let end = points.last?.time else {
            return
        }

        let bounds = scale.range(for: points.flatMap { point in series.compactMap { $0.value(point) } })
        let inset: CGFloat = 2
        let span = history.visibleSpan
        func position(_ point: HistoryPoint, _ value: Double) -> CGPoint {
            let x = size.width * (1 - (end - point.time) / span)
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
            let positions = Self.thinned(points.compactMap { point in item.value(point).map { position(point, $0) } })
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
                let fade = Gradient(colors: [item.color.opacity(0.5), item.color.opacity(0.08)])
                context.fill(area, with: .linearGradient(fade, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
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
                    let largest = apps.map { AppRow.amount(of: $0, by: model.appSort) }.max() ?? 0
                    ForEach(apps) { AppRow(app: $0, sort: model.appSort, largest: largest) }
                } else {
                    Text("Measuring…").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: AppRow.height * 5, alignment: .top)

            Text("100% CPU is one full core. Energy is CPU power only.\nSome macOS system processes can't be measured.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AppRow: View {
    static let height: CGFloat = 24

    let app: AppUsage
    let sort: AppSort
    let largest: Double

    static func amount(of app: AppUsage, by sort: AppSort) -> Double {
        switch sort {
        case .cpu:
            return app.cpuPercent
        case .energy:
            return app.watts ?? 0
        case .memory:
            return Double(app.memoryBytes)
        }
    }

    /// The color of the matching card.
    private var barColor: NSColor {
        switch sort {
        case .cpu:
            return MetricColor.cpu
        case .energy:
            return MetricColor.battery
        case .memory:
            return MetricColor.memory
        }
    }

    /// A bar behind the row, relative to the biggest app in the list.
    private var bar: some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: barColor).opacity(0.25))
                .frame(width: largest > 0 ? geometry.size.width * Self.amount(of: app, by: sort) / largest : 0)
        }
        .padding(.vertical, 1)
        .accessibilityHidden(true)
    }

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
                .frame(width: 52, alignment: .trailing)
            Text(app.watts.map(MetricFormatter.watts) ?? "–")
                .foregroundStyle(sort == .energy ? .primary : .secondary)
                .frame(width: 54, alignment: .trailing)
            Text(MetricFormatter.bytes(app.memoryBytes))
                .foregroundStyle(sort == .memory ? .primary : .secondary)
                .frame(width: 58, alignment: .trailing)
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .background(alignment: .leading) { bar }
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
    private static func extent(_ low: Double, _ high: Double) -> String {
        let ends = [low, high].map { String(format: "%.0f", $0) }
        return ends[0] == ends[1] ? ends[0] : ends.joined(separator: "–")
    }

    static func percentExtent(_ low: Double, _ high: Double) -> String {
        extent(low * 100, high * 100) + "%"
    }

    static func temperatureExtent(_ low: Double, _ high: Double) -> String {
        extent(low, high) + "°C"
    }

    /// Drain is positive, so a graph that includes charging runs from "in" to "out".
    static func wattsExtent(_ low: Double, _ high: Double) -> String {
        func text(_ watts: Double) -> String {
            String(format: "%.0f", abs(watts))
        }
        if low < -0.5, high > 0.5 {
            return "\(text(low)) in – \(text(high)) W out"
        }
        let ends = [abs(low), abs(high)].sorted()
        return extent(ends[0], ends[1]) + " W"
    }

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
