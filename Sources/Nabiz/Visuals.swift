import SwiftUI
import AppKit

// MARK: - Renkler (dataviz referans paleti: seri sırası sabit, durum renkleri ayrı)

extension Color {
    static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in
            let hex = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }
    // Seri renkleri (kimlik): 1 mavi, 2 turuncu, 3 su yeşili, 4 sarı
    static let s1 = dyn(0x257de0, 0x338ced)
    static let s2 = dyn(0xf47230, 0xe76624)
    static let s3 = dyn(0x00b894, 0x00a888)
    static let s4 = dyn(0xf2a600, 0xd28e05)
    // Durum renkleri (her zaman simge + etiketle)
    static let good = dyn(0x0aac23, 0x0aac23)
    static let warn = dyn(0xfbb315, 0xfbb315)
    static let crit = dyn(0xdc3c3d, 0xdc3c3d)
    static let track = Color.primary.opacity(0.1)
}

extension Level {
    var color: Color { switch self { case .calm: .good; case .busy: .warn; case .strained: .crit } }
    var icon: String { switch self { case .calm: "checkmark.circle.fill"; case .busy: "exclamationmark.triangle.fill"; case .strained: "xmark.octagon.fill" } }
    var title: String { switch self { case .calm: "Rahat"; case .busy: "Çalışıyor"; case .strained: "Zorlanıyor" } }
    var nsColor: NSColor { switch self { case .calm: .systemGreen; case .busy: .systemYellow; case .strained: .systemRed } }
}

// MARK: - Biçimlendirme

private let tr = Locale(identifier: "tr_TR")
func num(_ v: Double, _ digits: Int = 1) -> String { v.formatted(.number.precision(.fractionLength(digits)).locale(tr)) }
func rate(_ bps: Double) -> String { bytes(bps) + "/s" }
func bytes(_ b: Double) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var v = b, i = 0
    while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
    return "\(num(v, i == 0 || v == v.rounded() ? 0 : 1)) \(units[i])"
}
/// Disk boyutu (GB girer): küçük disklerde "0 GB" yazmasın.
func diskSize(_ gb: Double) -> String { gb < 1 ? "\(num(gb * 1000, 0)) MB" : "\(num(gb, gb < 10 ? 1 : 0)) GB" }
func duration(_ minutes: Int) -> String { minutes >= 60 ? "\(minutes / 60) sa \(minutes % 60) dk" : "\(minutes) dk" }
func pct(_ v: Double) -> String { String(format: "%%%.0f", v) }

// MARK: - Yapı taşları

/// Halka gösterge: iz + değer yayı + ortada sayı.
struct Ring: View {
    let value: Double        // 0-1
    let color: Color
    var size: CGFloat = 54
    var line: CGFloat = 7
    var text: String
    var caption: String? = nil

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().inset(by: line / 2).stroke(Color.track, lineWidth: line)
                Circle().inset(by: line / 2).trim(from: 0, to: min(1, max(0, value)))
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(value > 0.005 ? 1 : 0)
                Text(text).font(.system(size: size * 0.26, weight: .bold).monospacedDigit())
            }
            .frame(width: size, height: size)
            .animation(.easeOut(duration: 0.4), value: value)
            if let caption { Text(caption).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

/// Durum cümlesi: renk + simge + etiket, renk tek başına anlam taşımaz.
struct Verdict: View {
    let level: Level
    let text: String
    var body: some View {
        Label { Text(text).font(.caption).foregroundStyle(.primary) } icon: {
            Image(systemName: level.icon).foregroundStyle(level.color)
        }
    }
}

/// Yatay çubuk (değer 0-1).
struct Bar: View {
    let value: Double
    let color: Color
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.track)
                Capsule().fill(color).frame(width: max(height, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: height)
    }
}

/// Parçalı çubuk: parçalar arasında 2 px boşluk.
struct StackedBar: View {
    let parts: [(String, Double, Color)]
    var height: CGFloat = 14
    var body: some View {
        let total = max(0.0001, parts.map(\.1).reduce(0, +))
        GeometryReader { g in
            let avail = g.size.width - CGFloat(max(0, parts.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3).fill(parts[i].2)
                        .frame(width: max(0, avail * parts[i].1 / total))
                }
            }
        }
        .frame(height: height)
    }
}

/// Lejant öğesi: renkli işaret + metin rengiyle etiket.
struct Key: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Uygulama listesi satırı: ad + çubuk + değer.
struct ProcRow: View {
    let name: String
    let fraction: Double
    let value: String
    var color: Color = .s1
    var body: some View {
        HStack(spacing: 8) {
            Text(name).font(.caption).lineLimit(1).frame(width: 130, alignment: .leading)
            Bar(value: fraction, color: color, height: 7)
            Text(value).font(.caption.monospacedDigit()).frame(width: 64, alignment: .trailing)
        }
    }
}

/// Pil simgesi, doluluk durum rengiyle.
struct BatteryGlyph: View {
    let percent: Int
    let charging: Bool
    var body: some View {
        let lvl: Level = percent < 20 ? .strained : (percent < 40 ? .busy : .calm)
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.35), lineWidth: 2)
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 4).fill(lvl.color)
                        .frame(width: max(4, (g.size.width - 6) * Double(percent) / 100))
                        .padding(3)
                }
                HStack {
                    Spacer()
                    if charging { Image(systemName: "bolt.fill").font(.caption.bold()) }
                    Text("%\(percent)").font(.callout.bold().monospacedDigit())
                    Spacer()
                }
            }
            .frame(width: 92, height: 36)
            RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).frame(width: 4, height: 12)
        }
    }
}
