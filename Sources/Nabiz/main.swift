import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let sampler = Sampler()
    let prefs = Prefs()
    var item: NSStatusItem!
    let popover = NSPopover()
    var bag = Set<AnyCancellable>()
    var window: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        // Çentiğin arkasında kalmasın: ilk açılışta saate yakın (sağdan ~180 px) yerleştir.
        let posKey = "NSStatusItem Preferred Position nabiz"
        if UserDefaults.standard.object(forKey: posKey) == nil { UserDefaults.standard.set(180, forKey: posKey) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "nabiz"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PanelView(s: sampler, prefs: prefs))
        let p = prefs
        sampler.wants = { keys in !p.enabled.isDisjoint(with: keys.compactMap(CardKind.init(rawValue:))) }
        sampler.$samples.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateTitle() }.store(in: &bag)
        prefs.$bar.receive(on: RunLoop.main).sink { [weak self] _ in DispatchQueue.main.async { self?.updateTitle() } }.store(in: &bag)
        updateTitle()
        // Uygulama simgesine tekrar tıklanınca/Spotlight'tan açılınca paneli pencerede göster.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.kann.nabiz.show"), object: nil, queue: .main) { [weak self] _ in self?.showWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    /// Paneli normal bir pencerede aç (menü çubuğu doluysa da erişilebilir).
    func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 468, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Nabız"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: PanelView(s: sampler, prefs: prefs))
            w.setContentSize(NSSize(width: 468, height: min(760, (NSScreen.main?.visibleFrame.height ?? 800) - 40)))
            w.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                if !(self?.popover.isShown ?? false) { self?.sampler.panelOpen = false }
            }
            window = w
        }
        sampler.panelOpen = true
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Menü çubuğu: renkli nokta (yorgunluk) + seçilen değerler.
    func updateTitle() {
        guard let b = item.button, let l = sampler.latest else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let s = NSMutableAttributedString(string: "●", attributes: [.foregroundColor: Level.score(l.score).nsColor, .font: font])
        let text = barText(sampler, prefs.bar)
        if !prefs.bar.isEmpty { s.append(NSAttributedString(string: " " + text, attributes: [.font: font])) }
        b.attributedTitle = s
    }

    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            sampler.panelOpen = true
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) { if !(window?.isVisible ?? false) { sampler.panelOpen = false } }

    /// Paneli menüden sürükleyip ayrı pencere yapmaya izin ver.
    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }
}

// Test modu: `Nabiz --snapshot dosya.png [--scenario id] [--edit]`
// 20 sn ölçer, paneli açık + koyu PNG olarak kaydeder. Ayarları değiştirmez.
let args = CommandLine.arguments
if args.contains("--log-temps") {
    let sampler = Sampler()
    for _ in 0..<20 {
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        print(String(format: "ham %.1f  gösterilen %.1f", sampler.rawCPUTemp ?? -1, sampler.latest?.cpuTemp ?? -1))
        fflush(stdout)
    }
    exit(0)
}
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let path = args[i + 1]
    let sampler = Sampler()
    sampler.panelOpen = true
    let prefs = Prefs(persist: false)
    if let j = args.firstIndex(of: "--scenario"), j + 1 < args.count, let sc = Scenario.all.first(where: { $0.id == args[j + 1] }) {
        prefs.apply(sc)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(20))
    render(sampler, prefs, path, edit: args.contains("--edit"))
    exit(0)
}

func render(_ sampler: Sampler, _ prefs: Prefs, _ path: String, edit: Bool) {
    MainActor.assumeIsolated {
        for scheme in [ColorScheme.light, .dark] {
            let view = PanelView(s: sampler, prefs: prefs, scrollable: false, editing: edit)
                .environment(\.colorScheme, scheme)
                .background(scheme == .dark ? Color(white: 0.15) : Color(white: 0.96))
            let r = ImageRenderer(content: view)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: scheme == .dark ? "-koyu.png" : ".png")))
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
