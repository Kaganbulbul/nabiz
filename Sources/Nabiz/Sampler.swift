import Foundation
import Darwin
import IOKit
import IOKit.ps
import Sensors

struct Sample: Identifiable {
    let id = UUID()
    let date: Date
    let cpu: Double        // 0-100
    let cpuTemp: Double?   // °C
    let gpuTemp: Double?
    let power: Double?     // W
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

struct BatteryInfo {
    var percent: Int = 0
    var charging = false
    var onAC = false
    var minutesLeft: Int? = nil
    var cycles: Int? = nil
    var health: Int? = nil    // %
    var temp: Double? = nil
}

enum Level {
    case calm, busy, strained
    static func score(_ s: Double) -> Level { s < 40 ? .calm : (s < 70 ? .busy : .strained) }
    static func temp(_ t: Double?) -> Level { guard let t else { return .calm }; return t < 70 ? .calm : (t < 90 ? .busy : .strained) }
}

/// Mac'in yorgunluk puanı: CPU yükü, sıcaklık ve güç çekişinin ağırlıklı ortalaması.
func fatigueScore(cpu: Double, temp: Double?, power: Double?) -> Double {
    func clamp(_ v: Double) -> Double { min(100, max(0, v)) }
    let t = clamp(((temp ?? 40) - 40) / (95 - 40) * 100)
    let p = clamp(((power ?? 5) - 5) / (35 - 5) * 100)
    return clamp(0.4 * cpu + 0.4 * t + 0.2 * p)
}

final class Sampler: ObservableObject {
    static let interval: TimeInterval = 2
    static let maxSamples = 1800 // 1 saat

    @Published var samples: [Sample] = []
    @Published var procs: [ProcInfo] = []
    @Published var battery = BatteryInfo()
    @Published var temps: [(String, Double)] = []
    @Published var ramUsedGB: Double = 0
    @Published var ramTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    @Published var swapGB: Double = 0
    @Published var pressure: Int = 1 // 1 normal, 2 uyarı, 4 kritik
    @Published var diskFreeGB: Double = 0
    @Published var diskTotalGB: Double = 0
    @Published var fanRPM: Double? = nil

    var latest: Sample? { samples.last }

    private var prevTicks: (UInt64, UInt64)?
    private var prevNet: (UInt64, UInt64, Date)?
    private var prevDisk: (UInt64, UInt64, Date)?
    private var timer: Timer?
    private var tick = 0
    private let cpuKeys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e", "Tp0f", "Tp0j"]
    private let gpuKeys = ["Tg0G", "Tg0H", "Tg1U", "Tg1k", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0f"]

    init() {
        _ = nabiz_smc_open()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.sample() }
    }

    private func sample() {
        tick += 1
        let cpu = cpuUsage()
        let hid = hidTemps()
        let cpuT = smcAverage(cpuKeys) ?? average(hid.filter { $0.0.contains("tdie") }.map(\.1))
        let gpuT = smcAverage(gpuKeys)
        let pw = valid(nabiz_smc_read("PSTR"), 0, 300)
        let (inR, outR) = netRates()
        let (rR, wR) = diskRates()
        let ram = memory()

        var t: [(String, Double)] = []
        if let cpuT { t.append(("İşlemci", cpuT)) }
        if let gpuT { t.append(("Ekran kartı", gpuT)) }
        if let ssd = average(hid.filter { $0.0.contains("NAND") }.map(\.1)) { t.append(("SSD", ssd)) }
        if let bat = average(hid.filter { $0.0.contains("battery") }.map(\.1)) { t.append(("Pil", bat)) }
        temps = t
        fanRPM = valid(nabiz_smc_read("F0Ac"), 0, 10000)

        let s = Sample(date: Date(), cpu: cpu, cpuTemp: cpuT, gpuTemp: gpuT, power: pw, ram: ram,
                       netIn: inR, netOut: outR, diskRead: rR, diskWrite: wR,
                       score: fatigueScore(cpu: cpu, temp: cpuT, power: pw))
        samples.append(s)
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }

        if tick % 2 == 1 { topProcesses() }
        if tick % 15 == 1 { batteryInfo(); diskSpace() }
    }

    // MARK: - Helpers

    private func valid(_ v: Double, _ lo: Double, _ hi: Double) -> Double? { v.isNaN || v <= lo || v > hi ? nil : v }
    private func average(_ a: [Double]) -> Double? {
        let v = a.filter { $0 > 5 && $0 < 130 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
    private func smcAverage(_ keys: [String]) -> Double? { average(keys.map { nabiz_smc_read($0) }.filter { !$0.isNaN }) }

    private func hidTemps() -> [(String, Double)] {
        var buf = [nabiz_hid_temp](repeating: nabiz_hid_temp(), count: 96)
        let n = Int(nabiz_hid_temps(&buf, 96))
        return (0..<n).map { i in
            var item = buf[i]
            let name = withUnsafePointer(to: &item.name) { $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) } }
            return (name, item.celsius)
        }
    }

    private func cpuUsage() -> Double {
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        var ncpu: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &ncpu, &info, &count) == KERN_SUCCESS, let info else { return 0 }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(ncpu) {
            let b = Int(CPU_STATE_MAX) * i
            let user = UInt64(info[b + Int(CPU_STATE_USER)]), sys = UInt64(info[b + Int(CPU_STATE_SYSTEM)])
            let nice = UInt64(info[b + Int(CPU_STATE_NICE)]), idle = UInt64(info[b + Int(CPU_STATE_IDLE)])
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        defer { prevTicks = (busy, total) }
        guard let p = prevTicks, total > p.1 else { return 0 }
        return Double(busy - p.0) / Double(total - p.1) * 100
    }

    private func memory() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let page = Double(vm_kernel_page_size)
        let used = (Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
        ramUsedGB = used / 1_073_741_824

        var level: Int32 = 1; var sz = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &sz, nil, 0) == 0 { pressure = Int(level) }
        var swap = xsw_usage(); var ssz = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &ssz, nil, 0) == 0 { swapGB = Double(swap.xsu_used) / 1_073_741_824 }
        return min(100, ramUsedGB / ramTotalGB * 100)
    }

    private func netRates() -> (Double, Double) {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return (0, 0) }
        defer { freeifaddrs(ifap) }
        var inB: UInt64 = 0, outB: UInt64 = 0
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            let name = String(cString: a.pointee.ifa_name)
            if a.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), !name.hasPrefix("lo"),
               let data = a.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                inB += UInt64(data.pointee.ifi_ibytes); outB += UInt64(data.pointee.ifi_obytes)
            }
            p = a.pointee.ifa_next
        }
        let now = Date()
        defer { prevNet = (inB, outB, now) }
        guard let pr = prevNet else { return (0, 0) }
        let dt = now.timeIntervalSince(pr.2)
        guard dt > 0, inB >= pr.0, outB >= pr.1 else { return (0, 0) } // sayaç sarması
        return (Double(inB - pr.0) / dt, Double(outB - pr.1) / dt)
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
        let url = URL(fileURLWithPath: "/")
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            diskFreeGB = Double(v.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000
            diskTotalGB = Double(v.volumeTotalCapacity ?? 0) / 1_000_000_000
        }
    }

    private func batteryInfo() {
        var b = BatteryInfo()
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
                b.percent = d[kIOPSCurrentCapacityKey] as? Int ?? 0
                b.charging = d[kIOPSIsChargingKey] as? Bool ?? false
                b.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0, !b.onAC { b.minutesLeft = m }
            }
        }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if svc != 0 {
            func prop(_ k: String) -> Int? { IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int }
            b.cycles = prop("CycleCount")
            if let maxC = prop("AppleRawMaxCapacity"), let design = prop("DesignCapacity"), design > 0 {
                b.health = min(100, Int((Double(maxC) / Double(design) * 100).rounded()))
            }
            if let t = prop("Temperature") { b.temp = Double(t) / 100 }
            IOObjectRelease(svc)
        }
        battery = b
    }

    private func topProcesses() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/ps")
            task.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm=", "-r"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(7)
            let list: [ProcInfo] = lines.compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
                guard parts.count == 4, let pid = Int(parts[0]), let c = Double(parts[1]), let rss = Double(parts[2]) else { return nil }
                return ProcInfo(id: pid, name: String(parts[3]), cpu: c, memMB: rss / 1024)
            }
            DispatchQueue.main.async { self?.procs = list }
        }
    }
}
