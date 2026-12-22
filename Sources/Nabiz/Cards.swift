import SwiftUI
import Charts

/// Kart çerçevesi: başlık + içerik.
struct CardBox<C: View>: View {
    let kind: CardKind
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(kind.title, systemImage: kind.icon).font(.subheadline.bold())
                Spacer()
                if let trailing { trailing }
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
    }
}

struct CardView: View {
    let kind: CardKind
    @ObservedObject var s: Sampler
    let window: [Sample]
    @State private var procMode = 0 // 0 işlemci, 1 bellek

    var body: some View {
        switch kind {
        case .ozet: ozet
        case .sicaklik: sicaklik
        case .yorgunluk: yorgunluk
        case .kimYoruyor: kimYoruyor
        case .islemci: islemci
        case .gpu: gpu
        case .bellek: bellek
        case .disk: disk
        case .ag: ag
        case .pil: pil
        case .guc: guc
        case .fan: fan
        case .bluetooth: bluetooth
        }
    }

    private var l: Sample? { s.latest }
    private var timeAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisValueLabel(format: .dateTime.hour().minute()) }
    }

    // MARK: Özet

    private var ozet: some View {
        let score = l?.score ?? 0
        let lvl = Level.score(score)
        let temp = l?.cpuTemp
        let top = s.procs.first
        return CardBox(kind: .ozet) {
            HStack(alignment: .center, spacing: 14) {
                Ring(value: score / 100, color: lvl.color, size: 78, line: 10, text: "\(Int(score))", caption: "Yorgunluk")
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Ring(value: (l?.cpu ?? 0) / 100, color: Level.percent(l?.cpu ?? 0).color, size: 44, line: 5, text: pct(l?.cpu ?? 0), caption: "İşlemci")
                        Ring(value: (l?.gpu ?? 0) / 100, color: Level.percent(l?.gpu ?? 0).color, size: 44, line: 5, text: l?.gpu.map(pct) ?? "–", caption: "Ekran k.")
                        Ring(value: (l?.ram ?? 0) / 100, color: memoryLevel.color, size: 44, line: 5, text: pct(l?.ram ?? 0), caption: "RAM")
                        Ring(value: ((temp ?? 30) - 30) / 70, color: Level.temp(temp).color, size: 44, line: 5, text: temp.map { String(format: "%.0f°", $0) } ?? "–", caption: "Isı")
                    }
                    Verdict(level: lvl, text: "Mac \(lvl.title.lowercased())" + (top.map { " · en çok \($0.name)" } ?? "")).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Sıcaklık

    private var sicaklik: some View {
        CardBox(kind: .sicaklik) {
            Chart {
                RectangleMark(yStart: .value("", 90), yEnd: .value("", 110)).foregroundStyle(Color.crit.opacity(0.08))
                RectangleMark(yStart: .value("", 70), yEnd: .value("", 90)).foregroundStyle(Color.warn.opacity(0.08))
                ForEach(window) { x in
                    if let t = x.cpuTemp {
                        LineMark(x: .value("Zaman", x.date), y: .value("°C", t), series: .value("", "İşlemci"))
                            .foregroundStyle(by: .value("Sensör", "İşlemci")).lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    if let g = x.gpuTemp {
                        LineMark(x: .value("Zaman", x.date), y: .value("°C", g), series: .value("", "Ekran kartı"))
                            .foregroundStyle(by: .value("Sensör", "Ekran kartı")).lineStyle(StrokeStyle(lineWidth: 2))
                    }
                }
            }
            .chartForegroundStyleScale(["İşlemci": Color.s1, "Ekran kartı": Color.s2])
            .chartLegend(position: .top, alignment: .leading)
            .chartYScale(domain: 20...110)
            .chartYAxis { AxisMarks(values: [30, 50, 70, 90]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)°") } } }
            .chartXAxis(.hidden)
            .frame(height: 120)
            HStack(spacing: 14) {
                ForEach(s.temps, id: \.0) { name, t in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            Image(systemName: Level.temp(t).icon).font(.caption2).foregroundStyle(Level.temp(t).color)
                            Text(String(format: "%.0f°", t)).font(.callout.bold().monospacedDigit())
                        }
                        Text(name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if let h = s.hottest {
                Text(String(format: "İşlemci: %d çekirdek sensörünün ortalaması · en sıcağı %.0f°", s.cpuLive, h))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            let t = l?.cpuTemp
            Verdict(level: Level.temp(t), text: t == nil ? "Sıcaklık okunamadı" :
                        (Level.temp(t) == .calm ? "Serin · 70° altı normal" : (Level.temp(t) == .busy ? "Isınıyor · ağır iş normal" : "Çok sıcak · Mac kendini yavaşlatabilir")))
        }
    }

    // MARK: Yorgunluk (nabız şeridi)

    private var yorgunluk: some View {
        // ~60 dilime böl, her dilim ortalama puan; renk = durum.
        let n = 60
        let chunk = max(1, (window.count + n - 1) / n)
        let buckets: [(Date, Double)] = stride(from: 0, to: window.count, by: chunk).map { i in
            let part = window[i..<min(window.count, i + chunk)]
            return (part.first!.date, part.map(\.score).reduce(0, +) / Double(part.count))
        }
        let peak = window.max { $0.score < $1.score }
        return CardBox(kind: .yorgunluk) {
            Chart(Array(buckets.enumerated()), id: \.offset) { i, b in
                RectangleMark(xStart: .value("", Double(i) - 0.36), xEnd: .value("", Double(i) + 0.36),
                              yStart: .value("", 0), yEnd: .value("Puan", max(2, b.1)))
                    .foregroundStyle(Level.score(b.1).color)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            .chartXScale(domain: -0.5...Double(max(buckets.count, 20)) - 0.5)
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [40, 70]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)") } } }
            .chartXAxis(.hidden)
            .frame(height: 70)
            HStack(spacing: 10) {
                Key(color: .good, text: "0–40 rahat"); Key(color: .warn, text: "40–70 çalışıyor"); Key(color: .crit, text: "70+ zorlanıyor")
            }
            if let peak {
                Verdict(level: Level.score(peak.score), text: "Bu aralıkta en yüksek: \(Int(peak.score)) · \(peak.date.formatted(date: .omitted, time: .shortened))")
            }
        }
    }

    // MARK: Kim yoruyor

    private var kimYoruyor: some View {
        let picker = Picker("", selection: $procMode) { Text("İşlemci").tag(0); Text("Bellek").tag(1) }
            .pickerStyle(.segmented).labelsHidden().frame(width: 140).controlSize(.small)
        return CardBox(kind: .kimYoruyor, trailing: AnyView(picker)) {
            if procMode == 0 {
                let maxC = max(100, s.procs.map(\.cpu).max() ?? 100)
                ForEach(s.procs.prefix(6)) { p in ProcRow(name: p.name, fraction: p.cpu / maxC, value: pct(p.cpu), color: .s1) }
                if let p = s.procs.first {
                    Verdict(level: Level.percent(p.cpu / Double(max(1, s.cores.count))),
                            text: p.cpu < 99.5 ? "\(p.name) bir çekirdeğin \(pct(p.cpu)) kadarını kullanıyor" : "\(p.name) \(num(p.cpu / 100)) çekirdeklik işlem gücü kullanıyor")
                }
            } else {
                let maxM = s.memProcs.first?.memMB ?? 1
                ForEach(s.memProcs.prefix(6)) { p in
                    ProcRow(name: p.name, fraction: p.memMB / maxM, value: p.memMB >= 1024 ? "\(num(p.memMB / 1024)) GB" : String(format: "%.0f MB", p.memMB), color: .s2)
                }
            }
            if s.procs.isEmpty { Text("Ölçülüyor… birkaç saniye sürer").font(.caption).foregroundStyle(.secondary) }
        }
    }

    // MARK: İşlemci

    private var islemci: some View {
        CardBox(kind: .islemci) {
            HStack(alignment: .bottom, spacing: 16) {
                if s.cores.contains(where: \.efficiency) { coreGroup("Verimlilik", s.cores.filter(\.efficiency)) }
                coreGroup("Performans", s.cores.filter { !$0.efficiency })
                Spacer()
            }
            StackedBar(parts: [("Kullanıcı", s.cpuUser, .s1), ("Sistem", s.cpuSystem, .s2), ("Boşta", max(0, 100 - s.cpuUser - s.cpuSystem), .track)], height: 10)
            HStack(spacing: 10) {
                Key(color: .s1, text: "Uygulamalar \(pct(s.cpuUser))")
                Key(color: .s2, text: "Sistem \(pct(s.cpuSystem))")
                Spacer()
                Text("Yük \(num(s.load.0)) · \(num(s.load.1)) · \(num(s.load.2))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            let up = s.bootDate.map { Int(Date().timeIntervalSince($0) / 60) } ?? 0
            Verdict(level: Level.percent(l?.cpu ?? 0),
                    text: "Performans çekirdekleri \(pct(avg(s.cores.filter { !$0.efficiency }))) dolu · açık kalma: \(up / 1440) gün \(up % 1440 / 60) sa")
        }
    }

    private func avg(_ c: [Core]) -> Double { c.isEmpty ? 0 : c.map(\.usage).reduce(0, +) / Double(c.count) }

    private func coreGroup(_ title: String, _ cores: [Core]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(cores) { c in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.track)
                        RoundedRectangle(cornerRadius: 3).fill(c.efficiency ? Color.s3 : Color.s1)
                            .frame(height: max(3, 44 * c.usage / 100))
                    }
                    .frame(width: max(4, min(14, 372 / CGFloat(max(1, s.cores.count)) - 4)), height: 44)
                    .animation(.easeOut(duration: 0.3), value: c.usage)
                }
            }
            Text("\(title) (\(cores.count))").font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Ekran kartı

    private var gpu: some View {
        let gpuNow = l?.gpu
        let g = gpuNow ?? 0
        return CardBox(kind: .gpu) {
            HStack(spacing: 14) {
                Ring(value: g / 100, color: Level.percent(g).color, size: 64, line: 8, text: gpuNow.map(pct) ?? "–", caption: "Kullanım")
                Chart(window.filter { $0.gpu != nil }) { x in
                    AreaMark(x: .value("Zaman", x.date), y: .value("%", x.gpu ?? 0)).foregroundStyle(Color.s1.opacity(0.25))
                    LineMark(x: .value("Zaman", x.date), y: .value("%", x.gpu ?? 0)).foregroundStyle(Color.s1).lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("%\(v.as(Int.self) ?? 0)") } } }
                .chartXAxis(.hidden)
                .frame(height: 70)
            }
            Verdict(level: Level.percent(g), text: gpuNow == nil ? "Ekran kartı kullanımı okunamadı" : g < 60 ? "Ekran kartı rahat" : (g < 85 ? "Ekran kartı yoğun çalışıyor" : "Ekran kartı tam yükte · render/3D normal"))
        }
    }

    // MARK: Bellek

    private var memoryLevel: Level { s.pressure >= 4 ? .strained : (s.pressure >= 2 || s.swapGB > 4 ? .busy : .calm) }

    private var bellek: some View {
        let m = s.mem
        let topMem = s.memProcs.first
        let verdict: String = {
            if s.pressure >= 4 { return "Bellek baskısı kritik · uygulama kapat" }
            if s.swapGB > 4 { return "Takas \(num(s.swapGB, 0)) GB · RAM dar geliyor" + (topMem.map { " · en çok \($0.name) \(num($0.memMB / 1024)) GB" } ?? "") }
            if s.pressure >= 2 { return "Bellek baskısı yükseliyor" }
            return "Bellek rahat"
        }()
        return CardBox(kind: .bellek) {
            HStack(alignment: .firstTextBaseline) {
                Text(num(m.used)).font(.title2.bold().monospacedDigit())
                Text(String(format: "/ %.0f GB kullanımda", s.ramTotalGB)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("Takas \(num(s.swapGB)) GB").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            StackedBar(parts: [("Uygulama", m.app, .s1), ("Sabit", m.wired, .s2), ("Sıkıştırılmış", m.compressed, .s3), ("Önbellek", m.cache, .s4), ("Boş", m.free, .track)])
            HStack(spacing: 8) {
                Key(color: .s1, text: "Uygulama \(num(m.app))")
                Key(color: .s2, text: "Sabit \(num(m.wired))")
                Key(color: .s3, text: "Sıkışt. \(num(m.compressed))")
                Key(color: .s4, text: "Önbellek \(num(m.cache))")
            }
            Verdict(level: memoryLevel, text: verdict)
        }
    }

    // MARK: Disk

    private var disk: some View {
        CardBox(kind: .disk) {
            ForEach(s.volumes) { v in
                let free = v.freeGB / max(0.001, v.totalGB)
                let lvl: Level = v.id.path == "/" ? (v.freeGB < 20 ? .strained : (v.freeGB < 50 ? .busy : .calm))
                    : (free < 0.05 ? .strained : (free < 0.15 ? .busy : .calm))
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(v.name).font(.caption.bold())
                        Spacer()
                        Text(v.readOnly ? "salt okunur · \(diskSize(v.totalGB))" : "\(diskSize(v.freeGB)) boş / \(diskSize(v.totalGB))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        if v.ejectable { Button { s.eject(v) } label: { Image(systemName: "eject.fill") }.buttonStyle(.borderless).help("Çıkar") }
                    }
                    Bar(value: 1 - free, color: v.readOnly ? .s1 : lvl.color, height: 7)
                }
            }
            if let e = s.ejectError { Verdict(level: .busy, text: e) }
            mirrored(a: \.diskRead, b: \.diskWrite, aName: "Okuma", bName: "Yazma")
            HStack(spacing: 10) {
                Key(color: .s1, text: "Okuma \(rate(l?.diskRead ?? 0))")
                Key(color: .s2, text: "Yazma \(rate(l?.diskWrite ?? 0))")
            }
            if !s.diskProcs.isEmpty {
                let mx = s.diskProcs.map { $0.a + $0.b }.max() ?? 1
                ForEach(s.diskProcs) { p in ProcRow(name: p.name, fraction: (p.a + p.b) / mx, value: rate(p.a + p.b), color: .s1) }
            }
            let free = s.rootDiskFree
            Verdict(level: free < 20 ? .strained : (free < 50 ? .busy : .calm), text: String(format: "Ana diskte %.0f GB boş", free) + (free < 50 ? " · yer açmayı düşün" : ""))
        }
    }

    /// Ayna grafik: üstte a (mavi), altta b (turuncu).
    private func mirrored(a: KeyPath<Sample, Double>, b: KeyPath<Sample, Double>, aName: String, bName: String) -> some View {
        Chart(window) { x in
            AreaMark(x: .value("Zaman", x.date), y: .value("B/s", x[keyPath: a]), series: .value("", aName)).foregroundStyle(Color.s1.opacity(0.85))
            AreaMark(x: .value("Zaman", x.date), y: .value("B/s", -x[keyPath: b]), series: .value("", bName)).foregroundStyle(Color.s2.opacity(0.85))
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { v in
                AxisGridLine()
                AxisValueLabel { Text(rate(abs(v.as(Double.self) ?? 0))) }
            }
        }
        .chartXAxis(.hidden)
        .frame(height: 80)
    }

    // MARK: Ağ

    private var ag: some View {
        CardBox(kind: .ag) {
            HStack(spacing: 10) {
                Verdict(level: s.online ? .calm : .strained, text: s.online ? "Bağlı · \(s.linkType)" : "Bağlantı yok")
                Spacer()
                Text("Yerel IP \(s.localIP)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 18) {
                VStack(alignment: .leading) {
                    Text("↓ \(rate(l?.netIn ?? 0))").font(.title3.bold().monospacedDigit())
                    Text("İndirme").font(.caption2).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text("↑ \(rate(l?.netOut ?? 0))").font(.title3.bold().monospacedDigit())
                    Text("Yükleme").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("\(bytes(s.totalIn)) ↓ · \(bytes(s.totalOut)) ↑").font(.caption.monospacedDigit())
                    Text("Nabız açıldığından beri").font(.caption2).foregroundStyle(.secondary)
                }
            }
            mirrored(a: \.netIn, b: \.netOut, aName: "İndirme", bName: "Yükleme")
            HStack(spacing: 10) { Key(color: .s1, text: "İndirme (üst)"); Key(color: .s2, text: "Yükleme (alt)") }
            if !s.netProcs.isEmpty {
                Text("İnterneti en çok kullananlar").font(.caption.bold()).padding(.top, 2)
                let mx = s.netProcs.map { $0.a + $0.b }.max() ?? 1
                ForEach(s.netProcs) { p in ProcRow(name: p.name, fraction: (p.a + p.b) / mx, value: rate(p.a + p.b), color: .s1) }
            }
        }
    }

    // MARK: Pil

    private var pil: some View {
        let b = s.battery
        return CardBox(kind: .pil) {
            if !b.present {
                Text("Pil yok").font(.caption)
            } else {
                HStack(spacing: 16) {
                    BatteryGlyph(percent: b.percent, charging: b.charging && !b.draining)
                    if let h = b.health {
                        Ring(value: Double(h) / 100, color: h >= 80 ? .good : (h >= 70 ? .warn : .crit), size: 50, line: 6, text: "%\(h)", caption: "Sağlık")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let c = b.cycles { Text("\(c) döngü").font(.caption.monospacedDigit()) }
                        if let t = s.temps.first(where: { $0.0 == "Pil" })?.1 ?? b.temp { Text(String(format: "%.0f° sıcaklık", t)).font(.caption.monospacedDigit()) }
                        if let m = b.minutesToFull, !b.draining { Text("Dolmasına \(duration(m))").font(.caption) }
                        else if let m = b.minutesLeft { Text("~\(duration(m)) (macOS tahmini)").font(.caption) }
                    }
                }
                // Enerji akışı
                HStack(spacing: 6) {
                    if b.onAC {
                        Image(systemName: "powerplug.fill").foregroundStyle(Color.s1)
                        Text(b.adapterW.map { "Priz \($0) W" } ?? "Priz").font(.caption)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "battery.50percent").foregroundStyle(Color.s2)
                        Text("Pil").font(.caption)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("Mac \(l?.power.map { num($0) } ?? "–") W").font(.caption.bold())
                    if b.onAC && b.draining {
                        Text("· pilden de güç çekiliyor").font(.caption).foregroundStyle(.secondary)
                    } else if b.charging {
                        Text("· pil doluyor").font(.caption).foregroundStyle(.secondary)
                    }
                }
                let worn = (b.health ?? 100) < 80
                let service = b.condition.map { $0 != "Normal" } ?? false
                if b.health == nil && b.condition == nil {
                    Text("Pil sağlığı henüz okunamadı").font(.caption).foregroundStyle(.secondary)
                } else {
                    Verdict(level: worn || service ? .busy : .calm,
                            text: worn ? "Pil yıpranmış · Apple servis eşiği %80" : (service ? "macOS pil durumu: \(b.condition ?? "")" : "Pil sağlıklı"))
                }
            }
        }
    }

    // MARK: Güç

    private var guc: some View {
        let now = l?.power
        let w = now ?? 0
        let lvl: Level = w < 15 ? .calm : (w < 30 ? .busy : .strained)
        let avgW = window.compactMap(\.power).reduce(0, +) / Double(max(1, window.compactMap(\.power).count))
        return CardBox(kind: .guc) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(now.map { num($0) } ?? "–").font(.system(size: 30, weight: .bold).monospacedDigit())
                Text("W şu an").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(now == nil ? "" : "ortalama \(num(avgW)) W").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Chart(window.filter { $0.power != nil }) { x in
                AreaMark(x: .value("Zaman", x.date), y: .value("W", x.power ?? 0)).foregroundStyle(Color.s1.opacity(0.25))
                LineMark(x: .value("Zaman", x.date), y: .value("W", x.power ?? 0)).foregroundStyle(Color.s1).lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0) W") } } }
            .chartXAxis(.hidden)
            .frame(height: 70)
            Verdict(level: lvl, text: now == nil ? "Güç bu Mac'te okunamıyor" : w < 15 ? "Hafif kullanım · pil dostu" : (w < 30 ? "Orta yük" : "Yüksek güç · pil hızlı biter, Mac ısınır"))
        }
    }

    // MARK: Fan

    private var fan: some View {
        CardBox(kind: .fan) {
            if s.fans.isEmpty {
                Text("Bu Mac'te fan bilgisi yok").font(.caption)
            }
            ForEach(s.fans) { f in
                let frac = f.max > f.min ? (f.rpm - f.min) / (f.max - f.min) : 0
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(s.fans.count > 1 ? "Fan \(f.id + 1)" : "Fan").font(.caption.bold())
                        Spacer()
                        Text(f.rpm < 1 ? "Duruyor" : "\(Int(f.rpm)) rpm").font(.caption.monospacedDigit())
                    }
                    Bar(value: f.rpm < 1 ? 0 : frac, color: Level.percent(frac * 100).color, height: 8)
                    Text("\(Int(f.min))–\(Int(f.max)) rpm aralığı").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let f = s.fans.first {
                Verdict(level: f.rpm < 1 ? .calm : Level.percent((f.rpm - f.min) / max(1, f.max - f.min) * 100),
                        text: f.rpm < 1 ? "Fan kapalı · Mac sessiz ve serin" : "Fan çalışıyor · soğutma devrede")
            }
        }
    }

    // MARK: Bluetooth

    private var bluetooth: some View {
        CardBox(kind: .bluetooth) {
            if s.bluetooth.isEmpty {
                Text("Pil bilgisi veren bağlı cihaz yok (AirPods, Magic Mouse, Klavye…)").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(s.bluetooth) { d in
                ProcRow(name: d.id, fraction: Double(d.percent) / 100, value: "%\(d.percent)",
                        color: d.percent < 20 ? .crit : (d.percent < 40 ? .warn : .good))
            }
        }
    }
}
