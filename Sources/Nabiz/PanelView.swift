import SwiftUI

enum Range: String, CaseIterable, Identifiable {
    case five = "5 dk", fifteen = "15 dk", hour = "1 sa"
    var id: String { rawValue }
    var seconds: TimeInterval { switch self { case .five: 300; case .fifteen: 900; case .hour: 3600 } }
}

/// Menü çubuğu metni (önizleme ve gerçek çubuk aynı fonksiyonu kullanır).
func barText(_ s: Sampler, _ fields: [BarField]) -> String {
    guard let l = s.latest else { return "–" }
    let parts: [String] = fields.map { f in
        switch f {
        case .sicaklik: return l.cpuTemp.map { String(format: "%.0f°", $0) } ?? "–°"
        case .puan: return "\(Int(l.score))"
        case .watt: return l.power.map { String(format: "%.0fW", $0) } ?? "–W"
        case .cpu: return String(format: "%.0f%%", l.cpu)
        case .gpu: return l.gpu.map { String(format: "G%.0f%%", $0) } ?? "G–"
        case .ram: return String(format: "R%.0f%%", l.ram)
        case .ag: return "↓" + bytes(l.netIn).replacingOccurrences(of: " ", with: "")
        }
    }
    return parts.joined(separator: " · ")
}

struct PanelView: View {
    @ObservedObject var s: Sampler
    @ObservedObject var prefs: Prefs
    var scrollable = true
    @State var editing = false
    @State private var range: Range = .fifteen

    private var window: [Sample] {
        let from = Date().addingTimeInterval(-range.seconds)
        return s.samples.filter { $0.date >= from }
    }
    private var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 900) - 40 }
    private let chartCards: Set<CardKind> = [.sicaklik, .yorgunluk, .gpu, .disk, .ag, .guc]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !editing { cards }
            else if scrollable {
                ScrollView { EditView(s: s, prefs: prefs) }.frame(maxHeight: maxHeight - 60).fixedSize(horizontal: false, vertical: true)
            } else { EditView(s: s, prefs: prefs) }
        }
        .padding(14)
        .frame(width: 440)
    }

    private var header: some View {
        let sc = Scenario.all.first { $0.id == prefs.scenario }
        return HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg").foregroundStyle(Level.score(s.latest?.score ?? 0).color)
            Text("Nabız").font(.headline)
            Text(sc.map { "· \($0.title)" } ?? "· Özel").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            if !editing && !prefs.visibleCards.filter(chartCards.contains).isEmpty {
                Picker("", selection: $range) { ForEach(Range.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 150).controlSize(.small)
            }
            Button { withAnimation(.easeInOut(duration: 0.2)) { editing.toggle() } } label: {
                Image(systemName: editing ? "checkmark.circle.fill" : "slider.horizontal.3")
            }
            .buttonStyle(.borderless).help(editing ? "Bitti" : "Paneli düzenle")
        }
    }

    @ViewBuilder private var cards: some View {
        let list = VStack(spacing: 10) {
            ForEach(prefs.visibleCards) { k in CardView(kind: k, s: s, window: window) }
            if prefs.visibleCards.isEmpty {
                Text("Hiç kart seçili değil. Sağ üstteki ayar düğmesinden ekle.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("2 sn'de bir ölçülür · son 1 saat").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Çık") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        if scrollable {
            ScrollView { list }.frame(maxHeight: maxHeight - 60).fixedSize(horizontal: false, vertical: true)
        } else { list }
    }
}

/// Düzenleme ekranı: senaryo, kartlar, menü çubuğu.
struct EditView: View {
    @ObservedObject var s: Sampler
    @ObservedObject var prefs: Prefs

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Senaryo", "Hazır bir düzen seç, sonra istediğin gibi değiştir.") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Scenario.all) { sc in
                        let on = prefs.scenario == sc.id
                        Button { withAnimation { prefs.apply(sc) } } label: {
                            VStack(spacing: 4) {
                                Image(systemName: sc.icon).font(.title3).frame(height: 22)
                                Text(sc.title).font(.caption.bold())
                                Text(sc.note).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.s1.opacity(0.18) : Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.s1 : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            section("Kartlar", "Dokun: aç/kapat · oklar: sırala") {
                VStack(spacing: 4) {
                    ForEach(prefs.order) { k in
                        let on = prefs.enabled.contains(k)
                        HStack(spacing: 8) {
                            Button { withAnimation { prefs.toggle(k) } } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.s1 : .secondary)
                                    Image(systemName: k.icon).frame(width: 18)
                                    Text(k.title).font(.callout)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if on {
                                Button { withAnimation { prefs.move(k, by: -1) } } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(prefs.visibleCards.first == k)
                                Button { withAnimation { prefs.move(k, by: 1) } } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(prefs.visibleCards.last == k)
                            }
                        }
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.primary.opacity(0.06) : .clear))
                        .opacity(on ? 1 : 0.6)
                    }
                }
            }
            section("Menü çubuğu", "Üstteki barda ne görünsün?") {
                // Canlı önizleme
                HStack(spacing: 6) {
                    Circle().fill(Level.score(s.latest?.score ?? 0).color).frame(width: 8, height: 8)
                    Text(barText(s, prefs.bar)).font(.system(size: 12, weight: .medium).monospacedDigit())
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                FlowChips(items: BarField.allCases, isOn: { prefs.bar.contains($0) }, title: \.title) { f in withAnimation { prefs.toggle(f) } }
            }
        }
    }

    private func section<C: View>(_ title: String, _ hint: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.bold())
                Text(hint).font(.caption2).foregroundStyle(.secondary)
            }
            content()
        }
    }
}

/// Seçilebilir etiketler (iki satıra sarılır).
struct FlowChips<T: Identifiable & Hashable>: View {
    let items: [T]
    let isOn: (T) -> Bool
    let title: KeyPath<T, String>
    let tap: (T) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items) { it in
                let on = isOn(it)
                Button { tap(it) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: on ? "checkmark" : "plus").font(.caption2.bold())
                        Text(it[keyPath: title]).font(.caption)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity)
                    .background(Capsule().fill(on ? Color.s1.opacity(0.2) : Color.primary.opacity(0.05)))
                    .overlay(Capsule().strokeBorder(on ? Color.s1 : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
