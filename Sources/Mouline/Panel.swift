import AppKit
import Charts
import ServiceManagement
import MoulineCore
import SwiftUI

struct Panel: View {
    let model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reading = model.hovered ?? model.current {
                Headline(reading: reading, isPast: model.hovered != nil).padding(.horizontal, 4)
                VStack(spacing: 4) {
                    Figures(reading: reading).padding(12).card()
                    Consumers(reading: reading).padding(12).card()
                    Curves(model: model).padding(12).card()
                }
                .framed()
            } else {
                Text(Texts.firstReading).foregroundStyle(Palette.secondary).padding(4)
            }
            if let failure = model.failure {
                Label("\(Texts.notSaved) \(failure)", systemImage: "exclamationmark.triangle").font(.system(size: 12))
            }
            Footer(model: model).padding(.horizontal, 4)
        }
        .padding(12)
        .frame(width: 400)
        .font(.system(size: 13))
        .foregroundStyle(Palette.text)
        .background(Palette.window)
        .task { await model.watch() }
    }
}

private struct Headline: View {
    let reading: Reading
    let isPast: Bool

    var body: some View {
        let verdict = reading.verdict
        VStack(alignment: .leading, spacing: 4) {
            Text(isPast ? Texts.time(reading.date) : Texts.now).font(.system(size: 12)).foregroundStyle(Palette.secondary)
            HStack(spacing: 8) {
                Image(systemName: verdict.symbol).foregroundStyle(verdict.color).frame(width: 24, height: 24)
                Text(verdict.title)
            }
            .font(.system(size: 20, weight: .semibold))
            // Two lines are always reserved: the panel does not move while the curves are hovered.
            Text(verdict.detail(reading, isPast: isPast)).foregroundStyle(Palette.secondary).lineLimit(2, reservesSpace: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Figures: View {
    let reading: Reading

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                figure(Texts.speed, reading.speedGHz.map { "\(Texts.number($0)) GHz" }, reading.fullSpeedGHz.map { Texts.outOf(Texts.number($0)) })
                figure(Texts.busyCores, Texts.number(reading.busyCores), Texts.allowed(reading))
                figure(Texts.memory, Texts.gigabytes(reading.memoryUsedGB), Texts.swapped(reading.swapUsedGB))
            }
            GridRow {
                figure(Texts.fans, reading.fanRPM.map(Texts.fanSpeed))
                figure(Texts.powerLimit, reading.powerLimitWatts.map { reading.isPowerLimited ? "\(Texts.number($0)) W" : Texts.noLimit })
                figure(Texts.chip, reading.chipCelsius.map { "\(Texts.number($0, 0)) °C" })
            }
        }
    }

    private func figure(_ title: String, _ value: String?, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            Text(value ?? Texts.unknown).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary).monospacedDigit() }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct Consumers: View {
    let reading: Reading
    private static let count = 5

    var body: some View {
        let consumers = reading.verdict.ranked(reading.consumers)
        VStack(spacing: 6) {
            row(Text(Texts.consumers).font(.system(size: 12, weight: .semibold)), Texts.coresColumn, Texts.memory)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
            ForEach(0..<Self.count, id: \.self) { index in
                let consumer = index < consumers.count ? consumers[index] : nil
                row(
                    HStack(spacing: 6) {
                        // A bubble marks the Claude Code conversations.
                        if consumer?.conversation != nil { Image(systemName: "bubble.left").foregroundStyle(Palette.secondary) }
                        Text(consumer?.name ?? " ").help(consumer?.name ?? "")
                    },
                    consumer.map { Texts.number($0.cores) } ?? "", consumer.map { Texts.gigabytes($0.memoryGB) } ?? "")
            }
        }
    }

    private func row(_ name: some View, _ cores: String, _ memory: String) -> some View {
        HStack(spacing: 8) {
            name.foregroundStyle(Palette.text).frame(maxWidth: .infinity, alignment: .leading)
            Text(cores).frame(width: 40, alignment: .trailing)
            Text(memory).frame(width: 56, alignment: .trailing)
        }
        .lineLimit(1)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

private struct Curves: View {
    let model: Model
    @AppStorage("period") private var period = Model.periods.last!

    var body: some View {
        let readings = model.readings(over: period)
        // The curves are about 300 points wide: more readings than that are averaged.
        let points = points(readings, every: period / 288)
        let cores = Double(model.current?.totalCores ?? 1)
        let fullSpeed = model.current?.fullSpeedGHz ?? points.compactMap(\.speedGHz).max() ?? 1
        VStack(alignment: .leading, spacing: 12) {
            Picker(Texts.period, selection: $period) {
                ForEach(Model.periods, id: \.self) { Text(Texts.duration($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            // At the regular size, a click makes the control wider than the panel, and everything shifts until the next reading.
            .controlSize(.small)
            .labelsHidden()
            curve(Texts.speed, readings, points, { $0.speedGHz }, { $0.speedGHz }, maximum: fullSpeed, showsHours: false)
            curve(Texts.busyCores, readings, points, { $0.busyCores }, { $0.busyCores }, maximum: cores, showsHours: true)
        }
    }

    private func curve(
        _ title: String, _ readings: ArraySlice<Reading>, _ points: [Point], _ value: @escaping (Point) -> Double?,
        _ hoveredValue: @escaping (Reading) -> Double?, maximum: Double, showsHours: Bool
    ) -> some View {
        let end = readings.last?.date ?? .now
        let start = end - period
        let restarts = restarts(readings.map(\.bootDate), since: start)
        let hour = Date.FormatStyle(locale: Texts.locale).hour()
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Chart {
                ForEach(points, id: \.date) { point in
                    if let value = value(point) {
                        AreaMark(x: .value("Time", point.date), y: .value(title, value), series: .value("Period", point.segment))
                            .foregroundStyle(Palette.text.opacity(0.08))
                        LineMark(x: .value("Time", point.date), y: .value(title, value), series: .value("Period", point.segment))
                            .foregroundStyle(Palette.text)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
                ForEach(restarts, id: \.self) { date in
                    RuleMark(x: .value("Time", date))
                        .foregroundStyle(Palette.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .annotation(position: date > end - period / 3 ? .leading : .trailing, alignment: .bottom, spacing: 6) {
                            if !showsHours { Text(Texts.restart).font(.system(size: 11)).foregroundStyle(Palette.secondary) }
                        }
                }
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: 0...maximum)
            // Hides what comes before the period, without cutting the thickness of a line at the top.
            .chartPlotStyle { $0.mask { Rectangle().padding(.vertical, -2) } }
            .chartYAxis {
                AxisMarks(values: [0, maximum]) { value in
                    AxisGridLine().foregroundStyle(Palette.stroke)
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            // Same width on both curves, so that their hours line up.
                            Text(Texts.number(number, number == number.rounded() ? 0 : 1))
                                .foregroundStyle(Palette.secondary)
                                .frame(width: 20, alignment: .leading)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: ticks(over: period, until: end)) { _ in
                    if showsHours {
                        AxisValueLabel(format: period > 3600 ? hour : hour.minute(), anchor: .top).foregroundStyle(Palette.secondary)
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    HoverMark(model: model, value: hoveredValue, proxy: proxy, geometry: geometry)
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let location) = phase, let plot = proxy.plotFrame,
                            let date: Date = proxy.value(atX: location.x - geometry[plot].minX)
                        else { return model.hovered = nil }
                        model.hovered = readings.filter { $0.date >= start }.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                    }
                }
            }
            .frame(height: showsHours ? 72 : 56)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Texts.chartSpoken(title, period, points.filter { $0.date >= start }.compactMap(value)))
        }
    }
}

/// Apart from the curves: drawing them all again at each move of the pointer would make it lag.
private struct HoverMark: View {
    let model: Model
    let value: (Reading) -> Double?
    let proxy: ChartProxy
    let geometry: GeometryProxy

    var body: some View {
        // Under a pointer that stays still, the hovered reading ends up leaving the period: x is then negative.
        if let reading = model.hovered, let plot = proxy.plotFrame, let x = proxy.position(forX: reading.date), x >= 0 {
            let frame = geometry[plot]
            Rectangle().fill(Palette.secondary).frame(width: 1, height: frame.height).position(x: frame.minX + x, y: frame.midY)
            if let value = value(reading), let y = proxy.position(forY: value) {
                Circle().fill(Palette.text).frame(width: 8, height: 8).padding(2).background(Palette.card, in: Circle())
                    .position(x: frame.minX + x, y: frame.minY + y)
            }
        }
    }
}

private struct Footer: View {
    let model: Model
    @State private var opensAtLogin = false
    @Environment(\.isCapture) private var isCapture

    var body: some View {
        HStack {
            if isCapture {
                Text(Texts.openAtLogin)
                Spacer()
                Image(systemName: "gearshape").foregroundStyle(Palette.secondary)
            } else {
                Toggle(Texts.openAtLogin, isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Spacer()
                Menu {
                    Button(Texts.showReadings) { NSWorkspace.shared.open(model.history.folder) }
                    Button(Texts.quit) { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Texts.options)
            }
        }
        .onAppear { opensAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setOpensAtLogin(_ on: Bool) {
        // The switch follows the real state: when macOS refuses, it stays where it was.
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
