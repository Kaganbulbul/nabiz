import SwiftUI
import Charts

extension Level {
    var color: Color { switch self { case .calm: .green; case .busy: .yellow; case .strained: .red } }
    var title: String { switch self { case .calm: "Rahat"; case .busy: "Çalışıyor"; case .strained: "Zorlanıyor" } }
}

func rate(_ bps: Double) -> String {
    let units = ["B/s", "KB/s", "MB/s", "GB/s"]
    var v = bps, i = 0
    while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
    return String(format: i == 0 ? "%.0f %@" : "%.1f %@", v, units[i])
}

enum Range: String, CaseIterable, Identifiable {
    case five = "5 dk", fifteen = "15 dk", hour = "1 sa"
    var id: String { rawValue }
    var seconds: TimeInterval { switch self { case .five: 300; case .fifteen: 900; case .hour: 3600 } }
}

struct PanelView: View {
    @ObservedObject var s: Sampler
    @State private var range: Range = .fifteen

    private var window: [Sample] {
        let from = Date().addingTimeInterval(-range.seconds)
        return s.samples.filter { $0.date >= from }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Picker("", selection: $range) { ForEach(Range.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            card("Sıcaklık geçmişi", icon: "thermometer.medium") { tempChart }
            card("Yorgunluk puanı", icon: "waveform.path.ecg") { scoreChart }
            card("Kim yoruyor?", icon: "flame") { procList }
            classics
            HStack {
                Text("Her 2 saniyede bir ölçülür · son 1 saat saklanır").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Çık") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 440)
    }

    // MARK: Header

    private var header: some View {
        let score = s.latest?.score ?? 0
        let lvl = Level.score(score)
        return HStack(spacing: 16) {
            Gauge(value: score, in: 0...100) {
                EmptyView()
            } currentValueLabel: {
                Text("\(Int(score))").font(.title2.bold().monospacedDigit())
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(lvl.color)
            .scaleEffect(1.3)
            .frame(width: 70, height: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text("Mac'in şu an: \(lvl.title)").font(.headline).foregroundStyle(lvl.color)
                HStack(spacing: 10) {
                    chip("cpu", String(format: "%%%.0f", s.latest?.cpu ?? 0))
                    if let t = s.latest?.cpuTemp { chip("thermometer.medium", String(format: "%.0f°", t), Level.temp(t).color) }
                    if let p = s.latest?.power { chip("bolt.fill", String(format: "%.1f W", p)) }
                    if let f = s.fanRPM { chip("fan", "\(Int(f)) rpm") } else { chip("fan", "Fan kapalı") }
                }
            }
            Spacer()
        }
    }

    private func chip(_ icon: String, _ text: String, _ color: Color = .primary) -> some View {
        Label(text, systemImage: icon).font(.caption.monospacedDigit()).foregroundStyle(color).labelStyle(.titleAndIcon)
    }

    private func card<C: View>(_ title: String, icon: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.subheadline.bold())
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    // MARK: Charts

    private var tempChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Chart {
                RectangleMark(yStart: .value("", 90), yEnd: .value("", 110)).foregroundStyle(.red.opacity(0.08))
                RectangleMark(yStart: .value("", 70), yEnd: .value("", 90)).foregroundStyle(.yellow.opacity(0.08))
                ForEach(window) { x in
                    if let t = x.cpuTemp {
                        LineMark(x: .value("Zaman", x.date), y: .value("°C", t), series: .value("", "İşlemci"))
                            .foregroundStyle(by: .value("Sensör", "İşlemci"))
                    }
                    if let g = x.gpuTemp {
                        LineMark(x: .value("Zaman", x.date), y: .value("°C", g), series: .value("", "Ekran kartı"))
                            .foregroundStyle(by: .value("Sensör", "Ekran kartı"))
                    }
                }
            }
            .chartForegroundStyleScale(["İşlemci": Color.orange, "Ekran kartı": Color.purple])
            .chartYScale(domain: 20...110)
            .chartYAxis { AxisMarks(values: [30, 50, 70, 90]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)°") } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.hour().minute()) } }
            .frame(height: 120)
            HStack(spacing: 12) {
                ForEach(s.temps, id: \.0) { name, t in
                    VStack(spacing: 0) {
                        Text(String(format: "%.0f°", t)).font(.callout.bold().monospacedDigit()).foregroundStyle(Level.temp(t).color)
                        Text(name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var scoreChart: some View {
        VStack(alignment: .leading, spacing: 4) {
            Chart(window) { x in
                AreaMark(x: .value("Zaman", x.date), y: .value("Puan", x.score))
                    .foregroundStyle(LinearGradient(colors: [.green.opacity(0.5), .yellow.opacity(0.5), .red.opacity(0.6)], startPoint: .bottom, endPoint: .top))
                LineMark(x: .value("Zaman", x.date), y: .value("Puan", x.score)).foregroundStyle(Level.score(x.score).color)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.hour().minute()) } }
            .frame(height: 70)
            Text("0–40 rahat · 40–70 çalışıyor · 70+ zorlanıyor. Puan = işlemci yükü %40 + sıcaklık %40 + güç %20.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var procList: some View {
        let maxCPU = max(100, s.procs.map(\.cpu).max() ?? 100)
        return VStack(spacing: 5) {
            ForEach(s.procs.prefix(6)) { p in
                HStack(spacing: 8) {
                    Text(p.name).font(.caption).lineLimit(1).frame(width: 140, alignment: .leading)
                    GeometryReader { g in
                        Capsule().fill(Level.score(p.cpu).color.opacity(0.8))
                            .frame(width: max(3, g.size.width * p.cpu / maxCPU))
                    }
                    .frame(height: 8)
                    Text(String(format: "%%%.0f", p.cpu)).font(.caption.monospacedDigit()).frame(width: 40, alignment: .trailing)
                    Text(p.memMB >= 1024 ? String(format: "%.1f GB", p.memMB / 1024) : String(format: "%.0f MB", p.memMB))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
                }
            }
        }
    }

    // MARK: Classics

    private var classics: some View {
        let l = s.latest
        return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                mini("RAM", "memorychip", value: String(format: "%.1f / %.0f GB", s.ramUsedGB, s.ramTotalGB),
                     fraction: (l?.ram ?? 0) / 100,
                     color: s.pressure >= 4 ? .red : (s.pressure >= 2 ? .yellow : .green),
                     note: s.pressure >= 4 ? "Bellek baskısı kritik" : (s.pressure >= 2 ? "Bellek baskısı var" : "Bellek rahat") + (s.swapGB > 0.1 ? String(format: " · takas %.1f GB", s.swapGB) : ""))
                mini("Disk", "internaldrive", value: String(format: "%.0f GB boş", s.diskFreeGB),
                     fraction: s.diskTotalGB > 0 ? 1 - s.diskFreeGB / s.diskTotalGB : 0,
                     color: s.diskFreeGB < 20 ? .red : (s.diskFreeGB < 50 ? .yellow : .green),
                     note: "Okuma \(rate(l?.diskRead ?? 0)) · Yazma \(rate(l?.diskWrite ?? 0))")
            }
            GridRow {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Ağ", systemImage: "network").font(.caption.bold())
                    Text("↓ \(rate(l?.netIn ?? 0))").font(.callout.monospacedDigit())
                    Text("↑ \(rate(l?.netOut ?? 0))").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Chart(window.suffix(150)) { x in
                        LineMark(x: .value("", x.date), y: .value("", x.netIn)).foregroundStyle(.blue)
                    }
                    .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 22)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
                let b = s.battery
                mini("Pil", b.charging ? "battery.100percent.bolt" : "battery.75percent", value: "%\(b.percent)" + (b.charging ? " · şarj oluyor" : (b.onAC ? " · prizde" : "")),
                     fraction: Double(b.percent) / 100,
                     color: b.percent < 20 ? .red : (b.percent < 40 ? .yellow : .green),
                     note: [b.health.map { "Sağlık %\($0)" }, b.cycles.map { "\($0) döngü" },
                            b.minutesLeft.map { "~\($0 / 60) sa \($0 % 60) dk (macOS tahmini)" }].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private func mini(_ title: String, _ icon: String, value: String, fraction: Double, color: Color, note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption.bold())
            Text(value).font(.callout.monospacedDigit())
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.12))
                    Capsule().fill(color).frame(width: g.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 6)
            Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }
}
