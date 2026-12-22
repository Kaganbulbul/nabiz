import Foundation
import SwiftUI

/// Panelde gösterilebilen kartlar.
enum CardKind: String, CaseIterable, Identifiable {
    case ozet, sicaklik, yorgunluk, kimYoruyor, islemci, gpu, bellek, disk, ag, pil, guc, fan, bluetooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ozet: "Özet halkaları"
        case .sicaklik: "Sıcaklık"
        case .yorgunluk: "Yorgunluk geçmişi"
        case .kimYoruyor: "Kim yoruyor?"
        case .islemci: "İşlemci çekirdekleri"
        case .gpu: "Ekran kartı"
        case .bellek: "Bellek (RAM)"
        case .disk: "Disk"
        case .ag: "Ağ"
        case .pil: "Pil"
        case .guc: "Güç (watt)"
        case .fan: "Fan"
        case .bluetooth: "Bluetooth pilleri"
        }
    }
    var icon: String {
        switch self {
        case .ozet: "circle.circle"
        case .sicaklik: "thermometer.medium"
        case .yorgunluk: "waveform.path.ecg"
        case .kimYoruyor: "flame"
        case .islemci: "cpu"
        case .gpu: "display"
        case .bellek: "memorychip"
        case .disk: "internaldrive"
        case .ag: "network"
        case .pil: "battery.75percent"
        case .guc: "bolt.fill"
        case .fan: "fan"
        case .bluetooth: "headphones"
        }
    }
}

/// Menü çubuğunda gösterilebilen değerler.
enum BarField: String, CaseIterable, Identifiable {
    case sicaklik, puan, watt, cpu, gpu, ram, ag
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sicaklik: "Sıcaklık"
        case .puan: "Yorgunluk"
        case .watt: "Watt"
        case .cpu: "İşlemci %"
        case .gpu: "Ekran kartı %"
        case .ram: "RAM %"
        case .ag: "İndirme hızı"
        }
    }
}

/// Kullanım senaryolarına göre hazır kart setleri. Seçtikten sonra düzenlenebilir.
struct Scenario: Identifiable {
    let id: String
    let title: String
    let icon: String
    let note: String
    let cards: [CardKind]
    let bar: [BarField]

    static let all: [Scenario] = [
        Scenario(id: "gunluk", title: "Günlük", icon: "sun.max", note: "Genel durum",
                 cards: [.ozet, .kimYoruyor, .bellek, .pil, .ag], bar: [.sicaklik, .puan]),
        Scenario(id: "render", title: "3D / Render", icon: "cube", note: "Blender ve 3D",
                 cards: [.ozet, .sicaklik, .gpu, .islemci, .guc, .fan, .kimYoruyor], bar: [.sicaklik, .gpu, .watt]),
        Scenario(id: "video", title: "Video & AI", icon: "film", note: "Video ve modeller",
                 cards: [.ozet, .sicaklik, .bellek, .disk, .kimYoruyor, .guc], bar: [.sicaklik, .ram, .puan]),
        Scenario(id: "kod", title: "Kodlama", icon: "chevron.left.forwardslash.chevron.right", note: "Claude, Codex, tarayıcı",
                 cards: [.ozet, .kimYoruyor, .bellek, .islemci, .ag], bar: [.cpu, .ram, .puan]),
        Scenario(id: "pil", title: "Pil tasarrufu", icon: "leaf", note: "Prizden uzakken",
                 cards: [.ozet, .pil, .guc, .kimYoruyor], bar: [.watt, .puan]),
        Scenario(id: "hepsi", title: "Hepsi", icon: "square.grid.3x3", note: "Her şey açık",
                 cards: CardKind.allCases, bar: [.sicaklik, .puan]),
    ]
}

final class Prefs: ObservableObject {
    static let store = UserDefaults(suiteName: "com.kann.nabiz.prefs") ?? .standard

    /// Kart sırası (tamamı) ve açık olanlar.
    @Published var order: [CardKind] { didSet { save() } }
    @Published var enabled: Set<CardKind> { didSet { save() } }
    @Published var bar: [BarField] { didSet { save() } }
    @Published var scenario: String { didSet { save() } }

    /// Panel kapanınca görünüm bırakıldığı için seçimler burada durur (kaydedilmez).
    @Published var range: Range = .fifteen
    @Published var procMode = 0

    private let persist: Bool

    init(persist: Bool = true) {
        self.persist = persist
        let d = Self.store
        let savedOrder = (d.stringArray(forKey: "order") ?? []).compactMap(CardKind.init(rawValue:))
        order = savedOrder + CardKind.allCases.filter { !savedOrder.contains($0) }
        if let e = d.stringArray(forKey: "enabled") { enabled = Set(e.compactMap(CardKind.init(rawValue:))) }
        else { enabled = Set(Scenario.all[0].cards) }
        if let b = d.stringArray(forKey: "bar") { bar = b.compactMap(BarField.init(rawValue:)) }
        else { bar = Scenario.all[0].bar }
        scenario = d.string(forKey: "scenario") ?? "gunluk"
        if d.stringArray(forKey: "order") == nil { apply(Scenario.all[0]) }
    }

    var visibleCards: [CardKind] { order.filter { enabled.contains($0) } }

    func apply(_ s: Scenario) {
        order = s.cards + CardKind.allCases.filter { !s.cards.contains($0) }
        enabled = Set(s.cards)
        bar = s.bar
        scenario = s.id
    }

    func toggle(_ c: CardKind) {
        if enabled.contains(c) { enabled.remove(c) } else { enabled.insert(c) }
        scenario = "ozel"
    }

    func toggle(_ f: BarField) {
        if let i = bar.firstIndex(of: f) { bar.remove(at: i) }
        else { bar = BarField.allCases.filter { bar.contains($0) || $0 == f } }
        scenario = "ozel"
    }

    func move(_ c: CardKind, by delta: Int) {
        guard let i = order.firstIndex(of: c) else { return }
        // Yalnız açık kartlar arasında yer değiştir.
        let vis = visibleCards
        guard let vi = vis.firstIndex(of: c), vis.indices.contains(vi + delta),
              let j = order.firstIndex(of: vis[vi + delta]) else { return }
        order.swapAt(i, j)
        scenario = "ozel"
    }

    private func save() {
        guard persist else { return }
        let d = Self.store
        d.set(order.map(\.rawValue), forKey: "order")
        d.set(enabled.map(\.rawValue), forKey: "enabled")
        d.set(bar.map(\.rawValue), forKey: "bar")
        d.set(scenario, forKey: "scenario")
    }
}
