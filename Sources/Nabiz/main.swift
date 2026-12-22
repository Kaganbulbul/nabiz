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
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Nabız"
            w.isReleasedWhenClosed = false
            w.tabbingMode = .disallowed
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary] // tam ekran uygulamanın üstünde de açılsın
            attachContent(w)
            w.center()
            for n in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in self?.syncPanelOpen() }
            }
            window = w
        }
        if let window { attachContent(window) }
        sampler.panelOpen = true
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Ağır ölçümler yalnız panel ya da pencere gerçekten görünürken çalışır (Dock'a küçültülmüş pencere görünür sayılmaz).
    private func syncPanelOpen() {
        DispatchQueue.main.async { [self] in
            let windowVisible = window?.isVisible ?? false
            sampler.panelOpen = popover.isShown || windowVisible
            // Görünmeyen SwiftUI paneli her ölçümde grafikleri yeniden çizip ~%10 CPU harcıyordu: içeriği bırak.
            if !popover.isShown { popover.contentViewController = nil }
            if let window {
                if windowVisible { attachContent(window) }
                else if window.contentViewController != nil { window.contentViewController = nil; window.contentView = NSView() }
            }
        }
    }

    private func attachContent(_ w: NSWindow) {
        guard w.contentViewController == nil else { return }
        let host = NSHostingController(rootView: PanelView(s: sampler, prefs: prefs))
        let top = NSPoint(x: w.frame.minX, y: w.frame.maxY)
        w.contentViewController = host
        w.setContentSize(host.view.fittingSize)
        w.setFrameTopLeftPoint(top)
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
            let host = NSHostingController(rootView: PanelView(s: sampler, prefs: prefs))
            host.sizingOptions = .preferredContentSize // kart ekleyip çıkarınca popover da boyutlansın
            popover.contentViewController = host
            // Gerçek boyutu göstermeden önce ver; yoksa 320×320 için konumlanıp sonradan sağa taşıyor.
            popover.contentSize = host.view.fittingSize
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            // Menü çubuğu gizliyken (tam ekran) simgenin yeri yok ve popover açılmaz: pencereye düş.
            guard popover.isShown else { popover.contentViewController = nil; showWindow(); return }
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) { syncPanelOpen() }

    /// Paneli menüden sürükleyip ayrı pencere yapmaya izin ver.
    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }
}

// Test modu: `Nabiz --snapshot dosya.png [--scenario id] [--edit]`
// 20 sn ölçer, paneli açık + koyu PNG olarak kaydeder. Ayarları değiştirmez.
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--verify") {
    // Doğrulama: Nabız'ın kendi kod yoluyla N sn ölç, ortalamaları yaz (scripts/verify.sh referanslarla karşılaştırır).
    let secs = Double(args.dropFirst(i + 1).first ?? "12") ?? 12
    let sampler = Sampler()
    sampler.wants = { _ in true }
    sampler.panelOpen = true
    let t0 = Date()
    RunLoop.main.run(until: t0.addingTimeInterval(secs))
    let w = sampler.samples.filter { $0.date > t0 }
    func m(_ f: (Sample) -> Double?) -> Double { let v = w.compactMap(f); return v.isEmpty ? .nan : v.reduce(0, +) / Double(v.count) }
    let b = sampler.battery
    var out: [(String, String)] = [
        ("samples", "\(w.count)"),
        ("cpu", String(format: "%.1f", m { $0.cpu })),
        ("cpu_temp", String(format: "%.1f", m { $0.cpuTemp })),
        ("cpu_source", sampler.cpuSource), ("cpu_keys", sampler.cpuKeys.joined(separator: ",")),
        ("gpu_keys", sampler.gpuKeys.joined(separator: ",")),
        ("cpu_temp_series", w.compactMap(\.cpuTemp).map { String(format: "%.1f", $0) }.joined(separator: " ")),
        ("hottest", String(format: "%.1f", sampler.hottest ?? .nan)),
        ("gpu_temp", String(format: "%.1f", m { $0.gpuTemp })),
        ("gpu", String(format: "%.1f", m { $0.gpu })),
        ("power_series", w.compactMap { x in x.power.map { String(format: "%.0f:%.2f", x.date.timeIntervalSince1970, $0) } }.joined(separator: " ")),
        ("power", String(format: "%.2f", m { $0.power })),
        ("ram_used_gb", String(format: "%.2f", sampler.mem.used)),
        ("ram_app_gb", String(format: "%.2f", sampler.mem.app)), ("ram_wired_gb", String(format: "%.2f", sampler.mem.wired)),
        ("ram_comp_gb", String(format: "%.2f", sampler.mem.compressed)),
        ("swap_gb", String(format: "%.2f", sampler.swapGB)), ("pressure", "\(sampler.pressure)"),
        ("net_in_kBs", String(format: "%.1f", m { $0.netIn } / 1000)), ("net_out_kBs", String(format: "%.1f", m { $0.netOut } / 1000)),
        ("disk_r_MBs", String(format: "%.2f", m { $0.diskRead } / 1_000_000)), ("disk_w_MBs", String(format: "%.2f", m { $0.diskWrite } / 1_000_000)),
        ("load1", String(format: "%.2f", sampler.load.0)),
        ("bat_pct", "\(b.percent)"), ("bat_cycles", "\(b.cycles ?? -1)"), ("bat_health", "\(b.health ?? -1)"),
        ("bat_cond", b.condition ?? "–"), ("bat_watts", String(format: "%.2f", b.watts ?? .nan)), ("bat_temp", String(format: "%.1f", b.temp ?? .nan)),
        ("bat_minutes", "\((b.onAC ? b.minutesToFull : b.minutesLeft) ?? -1)"), ("on_ac", "\(b.onAC)"),
        ("fans", sampler.fans.map { String(format: "%.0f", $0.rpm) }.joined(separator: ",")),
        ("bt", sampler.bluetooth.map { "\($0.id)=\($0.percent)" }.joined(separator: ";")),
        ("temps", sampler.temps.map { String(format: "%@=%.1f", $0.0, $0.1) }.joined(separator: ";")),
    ]
    for v in sampler.volumes { out.append(("vol", String(format: "%@ free=%.1fGB total=%.1fGB", v.name, v.freeGB, v.totalGB))) }
    out.append(("top_cpu", sampler.procs.prefix(5).map { String(format: "%@=%.1f", $0.name, $0.cpu) }.joined(separator: ";")))
    out.append(("top_mem", sampler.memProcs.prefix(5).map { String(format: "%@=%.0fMB", $0.name, $0.memMB) }.joined(separator: ";")))
    out.append(("top_disk", sampler.diskProcs.prefix(3).map { String(format: "%@=%.0fkB/s", $0.name, ($0.a + $0.b) / 1000) }.joined(separator: ";")))
    out.append(("top_net", sampler.netProcs.prefix(3).map { String(format: "%@=%.0fkB/s", $0.name, ($0.a + $0.b) / 1000) }.joined(separator: ";")))
    sampler.stopTop()
    for (k, v) in out { print("\(k)\t\(v)") }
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
