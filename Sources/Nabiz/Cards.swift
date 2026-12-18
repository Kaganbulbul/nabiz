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
        let temp = l?.cpuTemp ?? 0
        let top = s.procs.first
        return CardBox(kind: .ozet) {
            HStack(alignment: .center, spacing: 14) {
                Ring(value: score / 100, color: lvl.color, size: 78, line: 10, text: "\(Int(score))", caption: "Yorgunluk")
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Ring(value: (l?.cpu ?? 0) / 100, color: Level.percent(l?.cpu ?? 0).color, size: 44, line: 5, text: pct(l?.cpu ?? 0), caption: "İşlemci")
                        Ring(value: (l?.gpu ?? 0) / 100, color: Level.percent(l?.gpu ?? 0).color, size: 44, line: 5, text: pct(l?.gpu ?? 0), caption: "Ekran k.")
                        Ring(value: (l?.ram ?? 0) / 100, color: s.pressure >= 4 ? .crit : (s.pressure >= 2 ? .warn : .good), size: 44, line: 5, text: pct(l?.ram ?? 0), caption: "RAM")
                        Ring(value: (temp - 30) / 70, color: Level.temp(temp).color, size: 44, line: 5, text: String(format: "%.0f°", temp), caption: "Isı")
                    }
                    Verdict(level: lvl, text: "Mac \(lvl.title.lowercased())" + (top.map { " · en çok \($0.name)" } ?? ""))
                }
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
            if let r = s.rawCPUTemp, let t = l?.cpuTemp {
                Text(String(format: "Gösterilen: son ~10 sn ortalaması · anlık çip %.0f° (%.0f° fark)", r, abs(r - t)))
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
        let chunk = max(1, window.count / n)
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
                    Verdict(level: Level.percent(p.cpu / Double(max(1, s.cores.count))), text: "\(p.name) bir çekirdeğin %\(Int(p.cpu)) kadarını kullanıyor")
                }
            } else {
                let maxM = s.memProcs.first?.memMB ?? 1
                ForEach(s.memProcs.prefix(6)) { p in
                    ProcRow(name: p.name, fraction: p.memMB / maxM, value: p.memMB >= 1024 ? String(format: "%.1f GB", p.memMB / 1024) : String(format: "%.0f MB", p.memMB), color: .s2)
                }
            }
            if s.procs.isEmpty { Text("Panel açılınca ölçülüyor…").font(.caption).foregroundStyle(.secondary) }
        }
    }

    // MARK: İşlemci

    private var islemci: some View {
        CardBox(kind: .islemci) {
            HStack(alignment: .bottom, spacing: 16) {
                coreGroup("Verimlilik", s.cores.filter(\.efficiency))
                coreGroup("Performans", s.cores.filter { !$0.efficiency })
                Spacer()
            }
            StackedBar(parts: [("Kullanıcı", s.cpuUser, .s1), ("Sistem", s.cpuSystem, .s2), ("Boşta", max(0, 100 - s.cpuUser - s.cpuSystem), .track)], height: 10)
            HStack(spacing: 10) {
                Key(color: .s1, text: "Uygulamalar \(pct(s.cpuUser))")
                Key(color: .s2, text: "Sistem \(pct(s.cpuSystem))")
                Spacer()
                Text(String(format: "Yük %.1f · %.1f · %.1f", s.load.0, s.load.1, s.load.2)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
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
                    .frame(width: 14, height: 44)
                    .animation(.easeOut(duration: 0.3), value: c.usage)
                }
            }
            Text("\(title) (\(cores.count))").font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Ekran kartı

    private var gpu: some View {
        let g = l?.gpu ?? 0
        return CardBox(kind: .gpu) {
            HStack(spacing: 14) {
                Ring(value: g / 100, color: Level.percent(g).color, size: 64, line: 8, text: pct(g), caption: "Kullanım")
                Chart(window) { x in
                    AreaMark(x: .value("Zaman", x.date), y: .value("%", x.gpu ?? 0)).foregroundStyle(Color.s1.opacity(0.25))
                    LineMark(x: .value("Zaman", x.date), y: .value("%", x.gpu ?? 0)).foregroundStyle(Color.s1).lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("%\(v.as(Int.self) ?? 0)") } } }
                .chartXAxis(.hidden)
                .frame(height: 70)
            }
            Verdict(level: Level.percent(g), text: g < 60 ? "Ekran kartı rahat" : (g < 85 ? "Ekran kartı yoğun çalışıyor" : "Ekran kartı tam yükte · render/3D normal"))
        }
    }

    // MARK: Bellek

    private var bellek: some View {
        let m = s.mem
        let lvl: Level = s.pressure >= 4 ? .strained : (s.pressure >= 2 || s.swapGB > 4 ? .busy : .calm)
        let topMem = s.memProcs.first
        let verdict: String = {
            if s.pressure >= 4 { return "Bellek baskısı kritik · uygulama kapat" }
            if s.swapGB > 4 { return String(format: "Takas %.0f GB · RAM yetmiyor", s.swapGB) + (topMem.map { String(format: " · en çok %@ %.1f GB", $0.name, $0.memMB / 1024) } ?? "") }
            return "Bellek rahat"
        }()
        return CardBox(kind: .bellek) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.1f", m.used)).font(.title2.bold().monospacedDigit())
                Text(String(format: "/ %.0f GB kullanımda", s.ramTotalGB)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "Takas %.1f GB", s.swapGB)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            StackedBar(parts: [("Uygulama", m.app, .s1), ("Sabit", m.wired, .s2), ("Sıkıştırılmış", m.compressed, .s3), ("Önbellek", m.cache, .s4), ("Boş", m.free, .track)])
            HStack(spacing: 8) {
                Key(color: .s1, text: String(format: "Uygulama %.1f", m.app))
                Key(color: .s2, text: String(format: "Sabit %.1f", m.wired))
                Key(color: .s3, text: String(format: "Sıkışt. %.1f", m.compressed))
                Key(color: .s4, text: String(format: "Önbellek %.1f", m.cache))
            }
            Verdict(level: lvl, text: verdict)
        }
    }

    // MARK: Disk

    private var disk: some View {
        CardBox(kind: .disk) {
            ForEach(s.volumes) { v in
                let lvl: Level = v.freeGB < 20 ? .strained : (v.freeGB < 50 ? .busy : .calm)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(v.name).font(.caption.bold())
                        Spacer()
                        Text(String(format: "%.0f GB boş / %.0f GB", v.freeGB, v.totalGB)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        if v.ejectable { Button { s.eject(v) } label: { Image(systemName: "eject.fill") }.buttonStyle(.borderless).help("Çıkar") }
                    }
                    Bar(value: 1 - v.freeGB / max(1, v.totalGB), color: lvl.color, height: 7)
                }
            }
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
                AxisValueLabel { Text(bytes(abs(v.as(Double.self) ?? 0))) }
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
                    BatteryGlyph(percent: b.percent, charging: b.charging)
                    if let h = b.health {
                        Ring(value: Double(h) / 100, color: h >= 80 ? .good : (h >= 70 ? .warn : .crit), size: 50, line: 6, text: "%\(h)", caption: "Sağlık")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let c = b.cycles { Text("\(c) döngü").font(.caption.monospacedDigit()) }
                        if let t = b.temp { Text(String(format: "%.0f° sıcaklık", t)).font(.caption.monospacedDigit()) }
                        if let m = b.minutesToFull { Text("Dolmasına \(duration(m))").font(.caption) }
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
                    Text(String(format: "Mac %.1f W", l?.power ?? 0)).font(.caption.bold())
                    if let w = b.watts, abs(w) > 0.1 {
                        Text(w > 0 ? String(format: "· pile +%.1f W gidiyor", w) : String(format: "· pilden %.1f W çekiliyor", -w))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                let lvl: Level = (b.health ?? 100) < 80 ? .busy : .calm
                Verdict(level: lvl, text: (b.health ?? 100) < 80 ? "Pil yıpranmış · Apple servis eşiği %80" : "Pil sağlıklı" + (b.condition.map { " (\($0))" } ?? ""))
            }
        }
    }

    // MARK: Güç

    private var guc: some View {
        let w = l?.power ?? 0
        let lvl: Level = w < 15 ? .calm : (w < 30 ? .busy : .strained)
        let avgW = window.compactMap(\.power).reduce(0, +) / Double(max(1, window.compactMap(\.power).count))
        return CardBox(kind: .guc) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", w)).font(.system(size: 30, weight: .bold).monospacedDigit())
                Text("W şu an").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "ortalama %.1f W", avgW)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Chart(window) { x in
                AreaMark(x: .value("Zaman", x.date), y: .value("W", x.power ?? 0)).foregroundStyle(Color.s1.opacity(0.25))
                LineMark(x: .value("Zaman", x.date), y: .value("W", x.power ?? 0)).foregroundStyle(Color.s1).lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0) W") } } }
            .chartXAxis(.hidden)
            .frame(height: 70)
            Verdict(level: lvl, text: w < 15 ? "Hafif kullanım · pil dostu" : (w < 30 ? "Orta yük" : "Yüksek güç · pil hızlı biter, Mac ısınır"))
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
