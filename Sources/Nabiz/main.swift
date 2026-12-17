import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let sampler = Sampler()
    var item: NSStatusItem!
    let popover = NSPopover()
    var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PanelView(s: sampler))
        sampler.$samples.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateTitle() }.store(in: &bag)
        updateTitle()
    }

    /// Menü çubuğu: renkli nokta (yorgunluk) + sıcaklık + puan.
    func updateTitle() {
        guard let b = item.button, let l = sampler.latest else { return }
        let lvl = Level.score(l.score)
        let dot: NSColor = lvl == .calm ? .systemGreen : (lvl == .busy ? .systemYellow : .systemRed)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let s = NSMutableAttributedString(string: "● ", attributes: [.foregroundColor: dot, .font: font])
        let temp = l.cpuTemp.map { String(format: "%.0f°", $0) } ?? "–°"
        s.append(NSAttributedString(string: "\(temp) · \(Int(l.score))", attributes: [.font: font]))
        b.attributedTitle = s
    }

    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// Paneli menüden sürükleyip ayrı pencere yapmaya izin ver.
    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }
}

// Test modu: `Nabiz --snapshot dosya.png` 20 sn ölçer, paneli PNG olarak kaydeder.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[i + 1]
    let sampler = Sampler()
    RunLoop.main.run(until: Date().addingTimeInterval(20))
    MainActor.assumeIsolated {
    for scheme in [ColorScheme.light, .dark] {
        let view = PanelView(s: sampler).environment(\.colorScheme, scheme)
            .background(scheme == .dark ? Color(white: 0.15) : Color(white: 0.96))
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: scheme == .dark ? "-koyu.png" : ".png")))
        }
    }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
