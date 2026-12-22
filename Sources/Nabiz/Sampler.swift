import Foundation
import Darwin
import IOKit
import IOKit.ps
import Network
import AppKit
import Sensors

// MARK: - Veri tipleri

struct Sample: Identifiable {
    let id = UUID()
    let date: Date
    let cpu: Double        // 0-100
    let cpuTemp: Double?   // °C
    let gpuTemp: Double?
    let gpu: Double?       // 0-100
    let power: Double?     // W (tüm sistem)
    let ram: Double        // 0-100
    let netIn: Double      // bytes/s
    let netOut: Double
    let diskRead: Double   // bytes/s
    let diskWrite: Double
    let score: Double      // 0-100 "yorgunluk"
}

struct ProcInfo: Identifiable {
    let id: Int
    let name: String
    let cpu: Double
    let memMB: Double
}

struct ProcRate: Identifiable {
    let id: String
    let name: String
    let a: Double // gelen / okuma (B/s)
    let b: Double // giden / yazma (B/s)
}

struct Core: Identifiable {
    let id: Int
    let efficiency: Bool
    let usage: Double
}

struct MemBreakdown {
    var app = 0.0, wired = 0.0, compressed = 0.0, cache = 0.0, free = 0.0 // GB
    var used: Double { app + wired + compressed }
}

struct Volume: Identifiable {
    let id: URL
    let name: String
    let freeGB: Double
    let totalGB: Double
    let ejectable: Bool
    let readOnly: Bool
}

struct Fan: Identifiable {
    let id: Int
    let rpm: Double
    let min: Double
    let max: Double
}

struct BTDevice: Identifiable {
    let id: String
    let percent: Int
}

struct BatteryInfo {
    var present = false
    var percent: Int = 0
    var charging = false
    var onAC = false
    var minutesLeft: Int? = nil
    var minutesToFull: Int? = nil
    var cycles: Int? = nil
    var health: Int? = nil    // %
    var condition: String? = nil
    var temp: Double? = nil
    var watts: Double? = nil  // + şarj oluyor, - boşalıyor
    var draining: Bool { (watts ?? 0) < -0.5 }
    var adapterW: Int? = nil
}

enum Level {
    case calm, busy, strained
    static func score(_ s: Double) -> Level { s < 40 ? .calm : (s < 70 ? .busy : .strained) }
    static func temp(_ t: Double?) -> Level { guard let t else { return .calm }; return t < 70 ? .calm : (t < 90 ? .busy : .strained) }
    static func percent(_ p: Double) -> Level { p < 60 ? .calm : (p < 85 ? .busy : .strained) }
}

/// Mac'in yorgunluk puanı: CPU yükü, sıcaklık ve güç çekişinin ağırlıklı ortalaması.
func fatigueScore(cpu: Double, temp: Double?, power: Double?) -> Double {
    func clamp(_ v: Double) -> Double { min(100, max(0, v)) }
    let t = clamp(((temp ?? 40) - 40) / (95 - 40) * 100)
    let p = clamp(((power ?? 5) - 5) / (35 - 5) * 100)
    return clamp(0.4 * cpu + 0.4 * t + 0.2 * p)
}

// MARK: - Toplayıcı

final class Sampler: ObservableObject {
    static let interval: TimeInterval = 2
    static let maxSamples = 1800 // 1 saat

    @Published var samples: [Sample] = []
    @Published var procs: [ProcInfo] = []
    @Published var memProcs: [ProcInfo] = []
    @Published var diskProcs: [ProcRate] = []
    @Published var netProcs: [ProcRate] = []
    @Published var cores: [Core] = []
    @Published var cpuUser = 0.0
    @Published var cpuSystem = 0.0
    @Published var load: (Double, Double, Double) = (0, 0, 0)
    @Published var bootDate: Date? = nil
    @Published var battery = BatteryInfo()
    @Published var temps: [(String, Double)] = []
    @Published var mem = MemBreakdown()
    @Published var ramTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    @Published var swapGB: Double = 0
    @Published var pressure: Int = 1 // 1 normal, 2 uyarı, 4 kritik
    @Published var volumes: [Volume] = []
    @Published var ejectError: String?
    @Published var fans: [Fan] = []
    @Published var bluetooth: [BTDevice] = []
    @Published var online = true
    @Published var linkType = "–"
    @Published var localIP = "–"
    @Published var totalIn: Double = 0
    @Published var totalOut: Double = 0

    /// Panel açıkken pahalı ölçümler (süreç listeleri, nettop) çalışır.
    var panelOpen = false { didSet {
        if panelOpen && !oldValue { refreshHeavy(force: true) }
        if !panelOpen {
            stopTop()
            // Kapalı geçen süre ortalamaya girmesin, yeniden açılışta eski liste görünmesin.
            prevProcIO = [:]; prevProcIODate = nil
            diskProcs = []; netProcs = []
        }
    } }
    /// Hangi kartlar açık: pahalı ölçüm yalnız gerekiyorsa yapılır.
    var wants: (Set<String>) -> Bool = { _ in true }

    var latest: Sample? { samples.last }
    var rootDiskFree: Double { volumes.first(where: { $0.id.path == "/" })?.freeGB ?? 0 }

    private var prevCores: [(UInt32, UInt32, UInt32)] = [] // user, system, idle
    private var prevNet: (UInt64, UInt64, Date)?
    private var prevDisk: (UInt64, UInt64, Date)?
    private var prevProcIO: [Int32: (UInt64, UInt64)] = [:]
    private var prevProcIODate: Date?
    private var timer: Timer?
    private var tick = 0
    private var hid: [(String, Double)] = []
    private var lastHeavy = Date.distantPast
    private var lastNettop = Date.distantPast
    private var nettopRunning = false
    private let pathMonitor = NWPathMonitor()
    private let eCount: Int = {
        var v: Int32 = 0; var s = MemoryLayout<Int32>.size
        return sysctlbyname("hw.perflevel1.logicalcpu", &v, &s, nil, 0) == 0 ? Int(v) : 0
    }()
    /// Stats'in M3 listesi (Modules/Sensors/values.swift). Bu Mac'te var olanlar açılışta seçilir.
    private static let statsCPU = ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
    private static let statsGPU = ["Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A"]
    private(set) var cpuKeys: [String] = []
    private(set) var hotKeys: [String] = []   // çekirdek başı Tp sensörleri: en sıcak nokta
    private(set) var gpuKeys: [String] = []
    private(set) var cpuSource = "–"

    init() {
        _ = nabiz_smc_open()
        discoverSensors()
        var tv = timeval(); var s = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &tv, &s, nil, 0) == 0 { bootDate = Date(timeIntervalSince1970: TimeInterval(tv.tv_sec)) }
        pathMonitor.pathUpdateHandler = { [weak self] p in
            let type = p.usesInterfaceType(.wifi) ? "Wi-Fi" : (p.usesInterfaceType(.wiredEthernet) ? "Ethernet" : (p.usesInterfaceType(.cellular) ? "Hücresel" : "–"))
            DispatchQueue.main.async { self?.online = p.status == .satisfied; self?.linkType = type }
        }
        pathMonitor.start(queue: .global(qos: .utility))
        // Takılan/çıkarılan disk 30 sn'lik turu beklemeden listeye yansısın.
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.ejectError = nil; self?.diskSpace() }
        }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.sample() }
    }

    private func discoverSensors() {
        var buf = [(CChar, CChar, CChar, CChar, CChar)](repeating: (0, 0, 0, 0, 0), count: 512)
        let n = Int(nabiz_smc_keys("T", &buf, 512))
        let all: [String] = (0..<n).map { i in withUnsafeBytes(of: buf[i]) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) } }
        let live = all.filter { let v = nabiz_smc_read($0); return v > 5 && v < 130 }
        cpuKeys = Self.statsCPU.filter(live.contains)
        cpuSource = "Stats ile aynı sensörler (\(cpuKeys.count))"
        if cpuKeys.isEmpty { cpuKeys = live.filter { $0.hasPrefix("Te") || $0.hasPrefix("Tp") }; cpuSource = "SMC çekirdek sensörleri (\(cpuKeys.count))" }
        hotKeys = live.filter { $0.hasPrefix("Tp") }
        gpuKeys = Self.statsGPU.filter(live.contains)
        if gpuKeys.isEmpty { gpuKeys = live.filter { $0.hasPrefix("Tg") } }
        if cpuKeys.isEmpty { cpuSource = "HID (PMU)" }
    }

    private func sample() {
        tick += 1
        let cpu = cpuUsage()
        // SSD ve pil yavaş ısınır, HID okuması pahalı: SMC varken 10 sn'de bir yeter.
        if cpuKeys.isEmpty || tick % 5 == 1 { hid = hidTemps() }
        // Ham çip sıcaklığı saniyeler içinde 10-15° oynar; ekrana ~10 sn'lik yumuşatılmış değer gider.
        // Kaynak açılışta bir kez seçilir; SMC ve HID ölçekleri (~15° fark) asla karıştırılmaz.
        let cpuRaw = cpuKeys.isEmpty ? average(hid.filter { $0.0.contains("tdie") }.map(\.1)) : smcAverage(cpuKeys)
        let gpuRaw = smcAverage(gpuKeys)
        // Stats'in "Hottest CPU"su: ortalamayla aynı sensörlerin en yükseği, aynı yumuşatmayla.
        let hotRaw = cpuKeys.compactMap { k -> Double? in lastKey[k].flatMap { Date().timeIntervalSince($0.1) < 10 ? $0.0 : nil } }.max()
        hottest = smooth(&hotSmooth, hotRaw)
        let cpuT = smooth(&cpuSmooth, cpuRaw)
        let gpuT = smooth(&gpuSmooth, gpuRaw)
        rawCPUTemp = cpuRaw
        let pw = valid(nabiz_smc_read("PSTR"), 0, 300)
        let (inR, outR) = netRates()
        let (rR, wR) = diskRates()
        let ram = memory()
        let gpu = gpuUsage()

        var t: [(String, Double)] = []
        if let cpuT { t.append(("İşlemci", cpuT)) }
        if let gpuT { t.append(("Ekran kartı", gpuT)) }
        if let ssd = average(hid.filter { $0.0.contains("NAND") }.map(\.1)) { t.append(("SSD", ssd)) }
        if let bat = average(hid.filter { $0.0.contains("battery") }.map(\.1)) { t.append(("Pil", bat)) }
        temps = t
        readFans()

        let s = Sample(date: Date(), cpu: cpu, cpuTemp: cpuT, gpuTemp: gpuT, gpu: gpu, power: pw, ram: ram,
                       netIn: inR, netOut: outR, diskRead: rR, diskWrite: wR,
                       score: fatigueScore(cpu: cpu, temp: cpuT, power: pw))
        samples.append(s)
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }

        var la = [Double](repeating: 0, count: 3)
        if getloadavg(&la, 3) == 3 { load = (la[0], la[1], la[2]) }
        if tick % 5 == 1 { batteryInfo() }
        if tick % 15 == 1 { diskSpace(); localAddress() }
        if tick % 15 == 2 { bluetoothDevices() }
        refreshHeavy(force: false)
    }

    /// Süreç listeleri: panel açıkken 4 sn'de bir, nettop 10 sn'de bir.
    private func refreshHeavy(force: Bool) {
        guard panelOpen else { return }
        let now = Date()
        if force || now.timeIntervalSince(lastHeavy) >= 4 {
            lastHeavy = now
            if wants(["ozet", "kimYoruyor", "bellek"]) { topProcesses() } else { stopTop() }
            if wants(["disk"]) { diskProcesses() }
        }
        if wants(["ag"]) && !nettopRunning && (force || now.timeIntervalSince(lastNettop) >= 10) {
            lastNettop = now
            networkProcesses()
        }
    }

    // MARK: - Yardımcılar

    private func valid(_ v: Double, _ lo: Double, _ hi: Double) -> Double? { v.isNaN || v <= lo || v > hi ? nil : v }
    private func average(_ a: [Double]) -> Double? {
        let v = a.filter { $0 > 5 && $0 < 130 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
    /// Her sensör için son iyi değer: tek okuma başarısız olursa 10 sn eski değeri kullan.
    private(set) var cpuLive = 0
    private var lastKey: [String: (Double, Date)] = [:]
    private var cpuSmooth: Double?
    private var gpuSmooth: Double?
    private var hotSmooth: Double?
    @Published var rawCPUTemp: Double?
    @Published var hottest: Double?

    private func smcAverage(_ keys: [String]) -> Double? {
        let now = Date()
        let vals: [Double] = keys.compactMap { k in
            let v = nabiz_smc_read(k)
            if !v.isNaN, v > 5, v < 130 { lastKey[k] = (v, now); return v }
            if let (old, t) = lastKey[k], now.timeIntervalSince(t) < 10 { return old }
            return nil
        }
        if keys == cpuKeys { cpuLive = vals.count }
        return average(vals)
    }

    /// Hafif üstel ortalama: 2 sn'lik ölçümde ~4 sn zaman sabiti (Stats hiç yumuşatmıyor).
    private func smooth(_ state: inout Double?, _ raw: Double?) -> Double? {
        // smcAverage eski değeri zaten 10 sn tutuyor; o da yoksa gösterme.
        guard let raw else { state = nil; return nil }
        let next = state.map { $0 + 0.5 * (raw - $0) } ?? raw
        state = next
        return next
    }

    private func hidTemps() -> [(String, Double)] {
        var buf = [nabiz_hid_temp](repeating: nabiz_hid_temp(), count: 96)
        let n = Int(nabiz_hid_temps(&buf, 96))
        return (0..<n).map { i in
            var item = buf[i]
            let name = withUnsafePointer(to: &item.name) { $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) } }
            return (name, item.celsius)
        }
    }

    private func readFans() {
        let n = Int(valid(nabiz_smc_read("FNum"), -1, 8) ?? 0)
        fans = (0..<n).map { i in
            Fan(id: i, rpm: max(0, nabiz_smc_read("F\(i)Ac").nanTo0),
                min: nabiz_smc_read("F\(i)Mn").nanTo0, max: nabiz_smc_read("F\(i)Mx").nanTo0)
        }
    }

    private func cpuUsage() -> Double {
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        var ncpu: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &ncpu, &info, &count) == KERN_SUCCESS, let info else { return 0 }
        var now: [(UInt32, UInt32, UInt32)] = []
        for i in 0..<Int(ncpu) {
            let b = Int(CPU_STATE_MAX) * i
            func tick(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[b + Int(state)]) }
            now.append((tick(CPU_STATE_USER) &+ tick(CPU_STATE_NICE), tick(CPU_STATE_SYSTEM), tick(CPU_STATE_IDLE)))
        }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        defer { prevCores = now }
        guard prevCores.count == now.count else { return 0 }
        var cs: [Core] = []
        var dU: UInt64 = 0, dS: UInt64 = 0, dT: UInt64 = 0
        for (i, (c, p)) in zip(now, prevCores).enumerated() {
            let u = UInt64(c.0 &- p.0), s = UInt64(c.1 &- p.1), t = u + s + UInt64(c.2 &- p.2)
            dU += u; dS += s; dT += t
            cs.append(Core(id: i, efficiency: i < eCount, usage: t > 0 ? Double(u + s) / Double(t) * 100 : 0))
        }
        cores = cs
        guard dT > 0 else { return 0 }
        cpuUser = Double(dU) / Double(dT) * 100
        cpuSystem = Double(dS) / Double(dT) * 100
        return cpuUser + cpuSystem
    }

    private func gpuUsage() -> Double? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        guard let stats = IORegistryEntryCreateCFProperty(svc, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
              let u = stats["Device Utilization %"] as? Int else { return nil }
        return Double(u)
    }

    private func memory() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let gb = Double(vm_kernel_page_size) / 1_073_741_824
        var m = MemBreakdown()
        m.app = Double(stats.internal_page_count &- stats.purgeable_count) * gb
        m.wired = Double(stats.wire_count) * gb
        m.compressed = Double(stats.compressor_page_count) * gb
        m.cache = Double(stats.external_page_count + stats.purgeable_count) * gb
        m.free = max(0, ramTotalGB - m.app - m.wired - m.compressed - m.cache)
        mem = m

        var level: Int32 = 1; var sz = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &sz, nil, 0) == 0 { pressure = Int(level) }
        var swap = xsw_usage(); var ssz = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &ssz, nil, 0) == 0 { swapGB = Double(swap.xsu_used) / 1_073_741_824 }
        return min(100, m.used / ramTotalGB * 100)
    }

    /// 64 bit sayaçlar (if_data 32 bit, 4 GB'ta sarıyordu), yalnız fiziksel arayüzler (en*): VPN tünelleri ve AirDrop çift sayılmaz.
    private func netRates() -> (Double, Double) {
        var inB: UInt64 = 0, outB: UInt64 = 0
        guard nabiz_net_bytes(&inB, &outB) == 0 else { return (0, 0) }
        let now = Date()
        defer { prevNet = (inB, outB, now) }
        guard let pr = prevNet else { return (0, 0) }
        let dt = now.timeIntervalSince(pr.2)
        guard dt > 0, inB >= pr.0, outB >= pr.1 else { return (0, 0) } // sayaç sarması
        let i = Double(inB - pr.0), o = Double(outB - pr.1)
        totalIn += i; totalOut += o
        return (i / dt, o / dt)
    }

    private func localAddress() {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        var found = "–"
        while let a = p {
            let name = String(cString: a.pointee.ifa_name)
            if name.hasPrefix("en"), let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    found = String(cString: host); break
                }
            }
            p = a.pointee.ifa_next
        }
        localIP = found
    }

    private func diskRates() -> (Double, Double) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(iter) }
        var r: UInt64 = 0, w: UInt64 = 0
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            if let props = IORegistryEntryCreateCFProperty(svc, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                r += (props["Bytes (Read)"] as? UInt64) ?? 0
                w += (props["Bytes (Write)"] as? UInt64) ?? 0
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        let now = Date()
        defer { prevDisk = (r, w, now) }
        guard let p = prevDisk else { return (0, 0) }
        let dt = now.timeIntervalSince(p.2)
        guard dt > 0, r >= p.0, w >= p.1 else { return (0, 0) }
        return (Double(r - p.0) / dt, Double(w - p.1) / dt)
    }

    private func diskSpace() {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeIsEjectableKey, .volumeIsBrowsableKey, .volumeAvailableCapacityKey, .volumeIsReadOnlyKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        volumes = urls.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable ?? true,
                  let total = v.volumeTotalCapacity, total > 0 else { return nil }
            let important = v.volumeAvailableCapacityForImportantUsage ?? 0
            let free = Double(important > 0 ? important : Int64(v.volumeAvailableCapacity ?? 0)) / 1_000_000_000
            return Volume(id: u, name: u.path == "/" ? "Macintosh HD" : (v.volumeName ?? u.lastPathComponent),
                          freeGB: free, totalGB: Double(total) / 1_000_000_000, ejectable: v.volumeIsEjectable ?? false,
                          readOnly: u.path != "/" && (v.volumeIsReadOnly ?? false))
        }
    }

    private func batteryInfo() {
        var b = BatteryInfo()
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
                b.present = true
                b.percent = d[kIOPSCurrentCapacityKey] as? Int ?? 0
                b.charging = d[kIOPSIsChargingKey] as? Bool ?? false
                b.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0, !b.onAC { b.minutesLeft = m }
                if let m = d[kIOPSTimeToFullChargeKey] as? Int, m > 0, b.charging { b.minutesToFull = m }
            }
        }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if svc != 0 {
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            func int(_ k: String) -> Int? { (prop(k) as? NSNumber)?.intValue }
            b.cycles = int("CycleCount")
            if let maxC = int("NominalChargeCapacity"), let design = int("DesignCapacity"), design > 0 {
                b.health = min(100, Int((Double(maxC) / Double(design) * 100).rounded()))
            }
            if let t = int("Temperature") { b.temp = Double(t) / 100 }
            if let v = (prop("Voltage") as? NSNumber)?.int64Value, let a = (prop("InstantAmperage") as? NSNumber)?.uint64Value {
                b.watts = Double(v) * Double(Int64(bitPattern: a)) / 1_000_000
            }
            if let ad = prop("AdapterDetails") as? [String: Any], let w = (ad["Watts"] as? NSNumber)?.intValue, w > 0 { b.adapterW = w }
            IOObjectRelease(svc)
        }
        // macOS'un kendi raporu (Sistem Bilgisi ile aynı sayı) varsa onu kullan.
        if let h = sysHealth { b.health = h }
        b.condition = sysCondition
        battery = b
        if Date().timeIntervalSince(lastSysReport) > 600 { lastSysReport = Date(); systemBatteryReport() }
    }

    private var sysHealth: Int?
    private var sysCondition: String?
    private var lastSysReport = Date.distantPast

    private func systemBatteryReport() {
        DispatchQueue.global(qos: .background).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPPowerDataType"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { return }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            task.waitUntilExit()
            var health: Int?, cond: String?
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("Maximum Capacity:") { health = Int(t.filter(\.isNumber)) }
                if t.hasPrefix("Condition:") {
                    let v = t.replacingOccurrences(of: "Condition:", with: "").trimmingCharacters(in: .whitespaces)
                    cond = ["Normal": "Normal", "Service Recommended": "Servis önerilir"][v] ?? v
                }
            }
            DispatchQueue.main.async {
                self?.sysHealth = health; self?.sysCondition = cond
                if let health { self?.battery.health = health }
                self?.battery.condition = cond
            }
        }
    }

    private func bluetoothDevices() {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }
        var list: [BTDevice] = []
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if let pct = (prop("BatteryPercent") as? NSNumber)?.intValue, let name = prop("Product") as? String,
               !list.contains(where: { $0.id == name }) {
                list.append(BTDevice(id: name, percent: pct))
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        bluetooth = list
    }

    // MARK: - Süreçler (yalnız panel açıkken)

    /// Aktivite Monitörü ile aynı yöntem: `top` (root yetkili, tüm süreçler), anlık %CPU ve bellek ayak izi.
    /// Panel açıkken tek bir `top -l 0 -s 4` akışı çalışır; panel kapanınca durur.
    private var topTask: Process?
    private var topBuffer = ""
    private var topRows: [ProcInfo] = []
    private var topBlocks = 0

    private func topProcesses() {
        guard topTask == nil else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        // -n verme: CPU'ya göre ilk N satır, boşta duran ama belleği dolduran süreçleri listeden düşürür.
        task.arguments = ["-l", "0", "-s", "4", "-o", "cpu", "-stats", "pid,cpu,mem,command"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak task] h in
            let chunk = String(decoding: h.availableData, as: UTF8.self)
            DispatchQueue.main.async { if let task, self?.topTask === task { self?.consumeTop(chunk) } }
        }
        task.terminationHandler = { [weak self] t in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { if self?.topTask === t { self?.topTask = nil } } // kendiliğinden ölürse yeniden başlar
        }
        topBlocks = 0; topRows = []; topBuffer = ""
        guard (try? task.run()) != nil else { return }
        topTask = task
    }

    func stopTop() {
        topTask?.terminate()
        topTask = nil
        procs = []; memProcs = []
    }

    private func consumeTop(_ chunk: String) {
        topBuffer += chunk
        while let nl = topBuffer.firstIndex(of: "\n") {
            let line = String(topBuffer[..<nl]); topBuffer.removeSubrange(...nl)
            if line.hasPrefix("Processes:") {
                topBlocks += 1
                if topBlocks > 2, !topRows.isEmpty { publishTop(topRows) } // ilk blok %CPU'yu 0 verir
                topRows = []
                continue
            }
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count == 4, let pid = Int(f[0]), let c = Double(f[1]), let mem = Self.topMem(String(f[2])) else { continue }
            var nb = [CChar](repeating: 0, count: 256)
            let full = proc_name(Int32(pid), &nb, 256) > 0 ? String(cString: nb) : f[3].trimmingCharacters(in: .whitespaces)
            topRows.append(ProcInfo(id: pid, name: full, cpu: c, memMB: mem))
        }
    }

    private func publishTop(_ all: [ProcInfo]) {
        procs = Array(all.sorted { $0.cpu > $1.cpu }.prefix(7))
        memProcs = Array(all.sorted { $0.memMB > $1.memMB }.prefix(7))
    }

    /// "3817M+", "8929K", "2G-" → MB
    static func topMem(_ s: String) -> Double? {
        var t = s; while let l = t.last, l == "+" || l == "-" { t.removeLast() }
        guard let u = t.last, let v = Double(t.dropLast()) else { return Double(t).map { $0 / 1_048_576 } }
        switch u { case "K": return v / 1024; case "M": return v; case "G": return v * 1024; case "B": return v / 1_048_576; default: return nil }
    }

    private func diskProcesses() {
        var pids = [Int32](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        guard n > 0 else { return }
        let now = Date()
        var cur: [Int32: (UInt64, UInt64)] = [:]
        var rates: [ProcRate] = []
        let dt = prevProcIODate.map { now.timeIntervalSince($0) } ?? 0
        for pid in pids.prefix(n) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard ok == 0 else { continue }
            cur[pid] = (info.ri_diskio_bytesread, info.ri_diskio_byteswritten)
            if dt > 0, let p = prevProcIO[pid], info.ri_diskio_bytesread >= p.0, info.ri_diskio_byteswritten >= p.1 {
                let r = Double(info.ri_diskio_bytesread - p.0) / dt, w = Double(info.ri_diskio_byteswritten - p.1) / dt
                if r + w > 1024 {
                    var buf = [CChar](repeating: 0, count: 256)
                    proc_name(pid, &buf, 256)
                    rates.append(ProcRate(id: "\(pid)", name: String(cString: buf), a: r, b: w))
                }
            }
        }
        prevProcIO = cur
        prevProcIODate = now
        diskProcs = Array(rates.sorted { $0.a + $0.b > $1.a + $1.b }.prefix(5))
    }

    private func networkProcesses() {
        nettopRunning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
            task.arguments = ["-P", "-L", "2", "-d", "-J", "bytes_in,bytes_out", "-x"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { DispatchQueue.main.async { self?.nettopRunning = false }; return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
            // İkinci blok = son 1 sn'deki fark.
            let lastHeader = lines.lastIndex { $0.hasPrefix(",bytes_in") } ?? -1
            let list: [ProcRate] = lines.suffix(from: lastHeader + 1).compactMap { line in
                let f = line.split(separator: ",", omittingEmptySubsequences: false)
                guard f.count >= 3, let i = Double(f[1]), let o = Double(f[2]), i + o > 0 else { return nil }
                let full = String(f[0])
                // nettop "ad.pid" verir ve adı 15 karakterde keser; tam adı pid'den al.
                let dot = full.range(of: ".", options: .backwards)
                var name = dot.map { String(full[..<$0.lowerBound]) } ?? full
                if let dot, let pid = Int32(full[dot.upperBound...]) {
                    var nb = [CChar](repeating: 0, count: 256)
                    if proc_name(pid, &nb, 256) > 0 { name = String(cString: nb) }
                }
                return ProcRate(id: full, name: name, a: i, b: o)
            }
            // Aynı adlı süreçler tek satır.
            let merged = Dictionary(grouping: list, by: \.name).map { name, g in
                ProcRate(id: name, name: name, a: g.reduce(0) { $0 + $1.a }, b: g.reduce(0) { $0 + $1.b })
            }
            let top = Array(merged.sorted { $0.a + $0.b > $1.a + $1.b }.prefix(5))
            DispatchQueue.main.async { if self?.panelOpen == true { self?.netProcs = top }; self?.nettopRunning = false }
        }
    }

    func eject(_ v: Volume) {
        ejectError = nil
        FileManager.default.unmountVolume(at: v.id, options: [.allPartitionsAndEjectDisk, .withoutUI]) { [weak self] err in
            DispatchQueue.main.async {
                if err != nil { self?.ejectError = "\(v.name) çıkarılamadı · bir uygulama kullanıyor olabilir" }
                self?.diskSpace()
            }
        }
    }
}

private extension Double {
    var nanTo0: Double { isNaN ? 0 : self }
}
