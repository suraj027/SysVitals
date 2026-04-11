//
//  SystemInfoProvider.swift
//  SysVitals
//
//  Real system data collection using Mach APIs and FileManager.
//

import Foundation
import Darwin
import IOKit

enum SystemInfoProvider {

    // MARK: - CPU Usage (delta-based via Mach host_processor_info)

    struct CPUTicks {
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
    }

    static func cpuTicks() -> CPUTicks {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return CPUTicks()
        }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var ticks = CPUTicks()
        for i in 0..<Int(numCPUs) {
            let offset = Int(CPU_STATE_MAX) * i
            ticks.user += UInt64(info[offset + Int(CPU_STATE_USER)])
            ticks.system += UInt64(info[offset + Int(CPU_STATE_SYSTEM)])
            ticks.idle += UInt64(info[offset + Int(CPU_STATE_IDLE)])
            ticks.nice += UInt64(info[offset + Int(CPU_STATE_NICE)])
        }

        return ticks
    }

    /// Returns per-core CPU tick snapshots. Use delta against a previous snapshot to compute usage.
    static func perCoreCPUTicks() -> [CPUTicks] {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        guard result == KERN_SUCCESS, let info = cpuInfo else { return [] }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var ticksArray: [CPUTicks] = []
        for i in 0..<Int(numCPUs) {
            let offset = Int(CPU_STATE_MAX) * i
            ticksArray.append(CPUTicks(
                user:   UInt64(info[offset + Int(CPU_STATE_USER)]),
                system: UInt64(info[offset + Int(CPU_STATE_SYSTEM)]),
                idle:   UInt64(info[offset + Int(CPU_STATE_IDLE)]),
                nice:   UInt64(info[offset + Int(CPU_STATE_NICE)])
            ))
        }
        return ticksArray
    }

    /// Computes per-core usage percentages from two consecutive snapshots.
    static func perCoreCPUUsage(previous: [CPUTicks], current: [CPUTicks]) -> [Double] {
        guard previous.count == current.count else { return [] }
        return zip(previous, current).map { cpuUsage(previous: $0, current: $1) }
    }

    static func cpuUsage(previous: CPUTicks, current: CPUTicks) -> Double {
        let deltaUser = current.user &- previous.user
        let deltaSystem = current.system &- previous.system
        let deltaIdle = current.idle &- previous.idle
        let deltaNice = current.nice &- previous.nice
        let total = deltaUser + deltaSystem + deltaIdle + deltaNice

        guard total > 0 else { return 0 }
        return Double(deltaUser + deltaSystem + deltaNice) / Double(total) * 100.0
    }

    // MARK: - Memory (via Mach host_statistics64)

    static var totalMemoryGB: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    }

    static func usedMemoryGB() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return 0 }

        // Match Activity Monitor: Used = Total - Free - Cached Files
        // free_count = truly unused pages
        // inactive_count ≈ cached files (reclaimable file-backed pages)
        // purgeable_count = purgeable pages (can be freed immediately)
        let pageSize = Double(vm_kernel_page_size)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let free = Double(stats.free_count) * pageSize
        let inactive = Double(stats.inactive_count) * pageSize
        let purgeable = Double(stats.purgeable_count) * pageSize

        return (total - free - inactive - purgeable) / 1_073_741_824
    }

    // MARK: - Swap (via sysctl vm.swapusage)

    static func swapUsage() -> (usedGB: Double, totalGB: Double) {
        var swapUsage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let result = sysctlbyname("vm.swapusage", &swapUsage, &size, nil, 0)
        guard result == 0 else { return (0, 0) }
        return (
            usedGB: Double(swapUsage.xsu_used) / 1_073_741_824,
            totalGB: Double(swapUsage.xsu_total) / 1_073_741_824
        )
    }

    // MARK: - GPU Usage (via IOKit IOAccelerator)

    static func gpuUsage() -> Double? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")

        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var entry: io_registry_entry_t = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }

            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = properties?.takeRetainedValue() as? [String: Any],
                  let perfStats = dict["PerformanceStatistics"] as? [String: Any] else {
                continue
            }

            // Apple Silicon typically reports "Device Utilization %"
            if let utilization = perfStats["Device Utilization %"] as? Int {
                return Double(utilization)
            }
            // Some systems use "GPU Activity(%)"
            if let utilization = perfStats["GPU Activity(%)"] as? Int {
                return Double(utilization)
            }
        }

        return nil
    }

    // MARK: - Hardware Info (one-time read at startup)

    /// Reads static machine details: model, chip, cores, RAM, OS version.
    static func hardwareInfo() -> HardwareInfo {
        var info = HardwareInfo()

        // Computer name
        info.computerName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName

        // Model identifier + marketing name from IOKit IOPlatformExpertDevice
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            info.modelIdentifier = ioDataString(service: service, key: "model")
                ?? sysctlString("hw.model") ?? ""
            // "product-name" is present on Apple Silicon (e.g. "MacBook Air")
            info.marketingName = ioDataString(service: service, key: "product-name")
                ?? derivedModelName(info.modelIdentifier)
        } else {
            info.modelIdentifier = sysctlString("hw.model") ?? ""
            info.marketingName = derivedModelName(info.modelIdentifier)
        }

        // Chip / CPU brand string
        info.chipName = sysctlString("machdep.cpu.brand_string") ?? ""

        // Core counts
        info.physicalCores = sysctlInt("hw.physicalcpu") ?? 0
        // Apple Silicon exposes P-core / E-core split via perflevel sysctl
        let pCores = sysctlInt("hw.perflevel0.physicalcpu") ?? 0
        let eCores = sysctlInt("hw.perflevel1.physicalcpu") ?? 0
        if pCores > 0 {
            info.performanceCores = pCores
            info.efficiencyCores  = eCores
        }

        // Per-level info (name + count) for grouping the per-core UI
        var levels: [CoreLevel] = []
        for i in 0...3 {
            guard let name  = sysctlString("hw.perflevel\(i).name"),
                  let count = sysctlInt("hw.perflevel\(i).physicalcpu"),
                  count > 0 else { break }
            levels.append(CoreLevel(name: name, count: count))
        }
        info.coreLevels = levels

        // GPU core count via IOKit AGXAccelerator
        info.gpuCores = gpuCoreCount()

        // Release year from lookup table
        if let year = modelYearTable[info.modelIdentifier] {
            info.modelYear = String(year)
        }

        // Total RAM
        info.totalRAMGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

        // macOS version
        let v = ProcessInfo.processInfo.operatingSystemVersion
        info.macOSVersion = "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"

        return info
    }

    /// Reads the GPU core count from the AGXAccelerator IOKit entry.
    private static func gpuCoreCount() -> Int {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator
        ) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return 0 }
        defer { IOObjectRelease(entry) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any],
              let count = dict["gpu-core-count"] as? Int else { return 0 }
        return count
    }

    /// Reads a Data-typed IORegistry property as a trimmed UTF-8 string.
    private static func ioDataString(service: io_service_t, key: String) -> String? {
        guard let cf = IORegistryEntryCreateCFProperty(
            service, key as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() else { return nil }

        if let data = cf as? Data {
            let s = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces))
            return s?.isEmpty == false ? s : nil
        }
        return cf as? String
    }

    // Maps model identifiers to their release year.
    // Covers Apple Silicon M1–M4 and Intel Macs from 2018 onward.
    private static let modelYearTable: [String: Int] = [
        // ── Intel (2018-2020) ─────────────────────────────────────────────
        "MacBookAir8,1": 2018, "MacBookAir8,2": 2019, "MacBookAir9,1": 2020,
        "MacBookPro15,1": 2018, "MacBookPro15,2": 2018,
        "MacBookPro15,3": 2019, "MacBookPro15,4": 2019,
        "MacBookPro16,1": 2019, "MacBookPro16,4": 2019,
        "MacBookPro16,2": 2020, "MacBookPro16,3": 2020,
        "iMac19,1": 2019, "iMac19,2": 2019,
        "iMac20,1": 2020, "iMac20,2": 2020,
        "MacMini8,1": 2018,
        "MacPro7,1": 2019,
        // ── M1 (2020-2021) ────────────────────────────────────────────────
        "MacBookAir10,1": 2020,
        "MacBookPro17,1": 2020,
        "MacMini9,1": 2020,
        "MacBookPro18,1": 2021, "MacBookPro18,2": 2021,
        "MacBookPro18,3": 2021, "MacBookPro18,4": 2021,
        "iMac21,1": 2021,      "iMac21,2": 2021,
        // ── M1 Max / Studio (2022) ────────────────────────────────────────
        "Mac13,1": 2022, "Mac13,2": 2022,
        // ── M2 (2022) ─────────────────────────────────────────────────────
        "Mac14,2": 2022,  // MacBook Air 13" M2
        "Mac14,7": 2022,  // MacBook Pro 13" M2
        // ── M2 Pro / Max / Ultra (2023) ───────────────────────────────────
        "Mac14,3": 2023,  // Mac mini M2
        "Mac14,5": 2023,  // MacBook Pro 14" M2 Pro
        "Mac14,6": 2023,  // MacBook Pro 16" M2 Pro/Max
        "Mac14,8": 2023,  // Mac Pro M2 Ultra
        "Mac14,9": 2023,  // MacBook Pro 14" M2
        "Mac14,10": 2023, // MacBook Pro 16" M2
        "Mac14,12": 2023, // Mac mini M2 Pro
        "Mac14,13": 2023, // Mac Studio M2 Max
        "Mac14,14": 2023, // Mac Studio M2 Ultra
        "Mac14,15": 2023, // MacBook Air 15" M2
        // ── M3 (2023) ─────────────────────────────────────────────────────
        "Mac15,3": 2023,  // MacBook Pro 14" M3
        "Mac15,4": 2023,  // iMac 24" M3 (8-core GPU)
        "Mac15,5": 2023,  // iMac 24" M3 (10-core GPU)
        "Mac15,6": 2023,  // MacBook Pro 14" M3 Pro
        "Mac15,7": 2023,  // MacBook Pro 14" M3 Max
        "Mac15,8": 2023,  // MacBook Pro 16" M3 Pro
        "Mac15,9": 2023,  // MacBook Pro 16" M3 Max
        "Mac15,10": 2023, // MacBook Pro 14" M3 (base)
        "Mac15,11": 2023, // MacBook Pro 16" M3 (base)
        // ── M3 (2024) ─────────────────────────────────────────────────────
        "Mac15,12": 2024, // MacBook Air 13" M3
        "Mac15,13": 2024, // MacBook Air 15" M3
        // ── M4 (2024) ─────────────────────────────────────────────────────
        "Mac16,1": 2024,  // MacBook Pro 14" M4
        "Mac16,3": 2024,  // iMac 24" M4
        "Mac16,5": 2024,  // Mac mini M4
        "Mac16,6": 2024,  // Mac mini M4 Pro
        "Mac16,7": 2024,  // MacBook Pro 14" M4 Pro
        "Mac16,8": 2024,  // MacBook Pro 16" M4 Pro
        "Mac16,10": 2024, // MacBook Pro 14" M4 Max
        "Mac16,11": 2024, // MacBook Pro 16" M4 Max
        // ── M4 Studio / Mac Pro (2025) ────────────────────────────────────
        "Mac17,1": 2025,  // Mac Studio M4 Max
        "Mac17,2": 2025,  // Mac Studio M4 Ultra
    ]

    /// Derives a friendly model name from an old-style identifier like "MacBookPro18,3".
    private static func derivedModelName(_ id: String) -> String {
        let map: [(String, String)] = [
            ("MacBookPro", "MacBook Pro"),
            ("MacBookAir", "MacBook Air"),
            ("MacBook",    "MacBook"),
            ("iMacPro",    "iMac Pro"),
            ("iMac",       "iMac"),
            ("MacPro",     "Mac Pro"),
            ("MacMini",    "Mac mini"),
            ("Mac",        "Mac"),
        ]
        for (prefix, name) in map where id.hasPrefix(prefix) { return name }
        return id
    }

    /// Reads a sysctl string value by name.
    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &buf, &size, nil, 0)
        return String(cString: buf)
    }

    /// Reads a sysctl integer value by name.
    private static func sysctlInt(_ name: String) -> Int? {
        var value = 0
        var size = MemoryLayout<Int>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    // MARK: - Temperature (via SMC)

    private static var smc: SMCService? = nil
    private static var smcAttempted = false

    private static func getSMC() -> SMCService? {
        if !smcAttempted {
            smcAttempted = true
            smc = SMCService()
        }
        return smc
    }

    // Priority-ordered SMC keys for CPU package temperature (Apple Silicon + Intel).
    // TCMb (CPU Package) is tried first as it best represents overall CPU temp.
    private static let cpuPackageKeys = [
        "TCMb",                            // Apple Silicon CPU package (M1/M2/M3/M4)
        "TC0P", "TC0E", "TC0D", "TC0F",   // Intel CPU package/die
    ]

    // Fallback per-core keys used only when no package sensor is available.
    private static let cpuCoreFallbackKeys = [
        "Tp09", "Tp0T", "Tp01", "Tp05",
        "Tp0D", "Tp0H", "Tp0L", "Tp0P",
        "Tp0X", "Tp0b",
        "Tc0a", "Tc1a", "Tc2a",
        "TCHP",
    ]

    // Known SMC keys for GPU temperature (used for menu bar / summary temp).
    private static let gpuTempKeys = [
        "TG0C", "TG0H",   // Apple Silicon GPU cluster
    ]

    /// Returns the CPU package temperature in °C (preferred), falling back to the
    /// highest per-core temperature if no package sensor is available.
    static func cpuTemperature() -> Double? {
        guard let smc = getSMC() else { return nil }

        for key in cpuPackageKeys {
            if let temp = smc.readTemperature(key: key) { return temp }
        }

        var maxTemp: Double?
        for key in cpuCoreFallbackKeys {
            if let temp = smc.readTemperature(key: key) {
                if maxTemp == nil || temp > maxTemp! { maxTemp = temp }
            }
        }
        return maxTemp
    }

    /// Returns the highest current GPU temperature in °C, or nil if unavailable.
    static func gpuTemperature() -> Double? {
        guard let smc = getSMC() else { return nil }

        var maxTemp: Double?
        for key in gpuTempKeys {
            if let temp = smc.readTemperature(key: key) {
                if maxTemp == nil || temp > maxTemp! {
                    maxTemp = temp
                }
            }
        }
        return maxTemp
    }

    // MARK: - All thermal sensors

    /// Ordered list of known SMC temperature keys with display names and categories.
    /// Ordered so that after reading, sorting by category index + name yields the expected display order.
    private static let knownSensorList: [(key: String, name: String, category: ThermalCategory)] = [
        // CPU – Apple Silicon efficiency / performance cores (flt type)
        ("Tp01", "Efficiency Core 1",           .cpu),
        ("Tp05", "Efficiency Core 2",           .cpu),
        ("Tp09", "Efficiency Core 3",           .cpu),
        ("Tp0D", "Efficiency Core 4",           .cpu),
        ("Tp0H", "Performance Core 1",          .cpu),
        ("Tp0L", "Performance Core 2",          .cpu),
        ("Tp0P", "Performance Core 3",          .cpu),
        ("Tp0T", "Performance Core 4",          .cpu),
        ("Tp0X", "Performance Core 5",          .cpu),
        ("Tp0b", "Performance Core 6",          .cpu),
        ("Tp0f", "Performance Core 7",          .cpu),
        ("Tp0j", "Performance Core 8",          .cpu),
        ("Tp0n", "Performance Core 9",          .cpu),
        ("Tp0r", "Performance Core 10",         .cpu),
        // CPU clusters / package
        ("Tc0a", "CPU Cluster 1",                   .cpu),
        ("Tc1a", "CPU Cluster 2",                   .cpu),
        ("Tc2a", "CPU Cluster 3",                   .cpu),
        ("TpPA", "Processor Package Proximity",     .cpu),
        ("TpPS", "Processor Package Proximity",     .cpu),
        ("TCHP", "CPU Heatsink Proximity",          .cpu),
        // Intel CPU
        ("TC0P", "CPU Proximity",   .cpu),
        ("TC0E", "CPU Die",         .cpu),
        ("TC0D", "CPU Die",         .cpu),
        ("TC0F", "CPU Package",     .cpu),
        // GPU – Apple Silicon
        ("TG0C", "GPU Cluster (5 Cores)", .gpu),
        ("TG0H", "GPU Cluster (5 Cores)", .gpu),
        // Hard Drive / SSD
        ("TH0A", "SSD", .hardDrive),
        ("TH0B", "SSD", .hardDrive),
        ("TH0D", "SSD", .hardDrive),
        ("TH0E", "SSD", .hardDrive),
        ("Ts0S", "SSD", .hardDrive),
        ("TH0C", "SSD", .hardDrive),
        // Palm Rest / Trackpad
        ("Ts0a", "Trackpad",          .palmRest),
        ("Ts0b", "Trackpad Actuator", .palmRest),
        ("Ts1a", "Palm Rest",         .palmRest),
        // Wireless
        ("TW0P", "Wireless Proximity", .wireless),
        ("TWDP", "Wireless Adapter",   .wireless),
        ("TSWM", "Wireless Module",    .wireless),
        ("TW0a", "Wireless",           .wireless),
    ]

    /// Reads all available thermal sensors from the known key list.
    /// Results are sorted by category display order, then alphabetically by name.
    static func allThermalSensors() -> [ThermalSensor] {
        guard let smc = getSMC() else { return [] }

        let categoryOrder: [ThermalCategory: Int] = Dictionary(
            uniqueKeysWithValues: ThermalCategory.allCases.enumerated().map { ($1, $0) }
        )

        var sensors: [ThermalSensor] = []
        var seenHardDriveNames = Set<String>()
        for entry in knownSensorList {
            if entry.category == .hardDrive {
                guard !seenHardDriveNames.contains(entry.name) else { continue }
            }
            guard let temp = smc.readTemperature(key: entry.key)
                             ?? smc.readTemperatureForced(key: entry.key),
                  temp > 0, temp < 150 else { continue }
            if entry.category == .hardDrive { seenHardDriveNames.insert(entry.name) }
            sensors.append(ThermalSensor(
                key: entry.key,
                name: entry.name,
                category: entry.category,
                temperature: temp
            ))
        }

        // Append deduplicated battery sensors (discovered separately)
        sensors.append(contentsOf: discoverBatterySensors())

        // Append dynamically discovered power supply sensors
        sensors.append(contentsOf: discoverPowerSupplySensors())

        // Append Thunderbolt / USB-C port sensors
        sensors.append(contentsOf: discoverThunderboltSensors())

        let keyOrder = Dictionary(uniqueKeysWithValues: knownSensorList.enumerated().map { ($1.key, $0) })
        let batteryTypeOrder = ["Battery", "Battery Gas Gauge", "Battery Management Unit", "Battery Proximity"]
        return sensors.sorted {
            let li = categoryOrder[$0.category] ?? 0
            let ri = categoryOrder[$1.category] ?? 0
            if li != ri { return li < ri }
            if $0.category == .battery && $1.category == .battery {
                let la = batteryTypeOrder.firstIndex(of: $0.name) ?? 99
                let ra = batteryTypeOrder.firstIndex(of: $1.name) ?? 99
                return la < ra
            }
            return (keyOrder[$0.key] ?? 0) < (keyOrder[$1.key] ?? 0)
        }
    }

    // Ordered candidate keys for each battery sensor type.
    // First key per type that returns a valid reading is used; others are skipped.
    static let batteryKeyCandidates: [(key: String, name: String)] = [
        ("TB0T", "Battery"),
        ("TB1T", "Battery"),
        ("TBf1", "Battery"),
        ("TBa1", "Battery Gas Gauge"),
        ("TBa2", "Battery Gas Gauge"),
        ("TBa0", "Battery Gas Gauge"),
        ("TBGa", "Battery Gas Gauge"),
        ("TBBS", "Battery Management Unit"),
        ("TBbs", "Battery Management Unit"),
        ("TBDM", "Battery Management Unit"),
        ("TBmB", "Battery Management Unit"),
        ("TBb2", "Battery Proximity"),
        ("TBb1", "Battery Proximity"),
        ("TBbT", "Battery Proximity"),
        ("TBbP", "Battery Proximity"),
    ]

    struct SMCKeyInfo {
        var key: String
        var name: String
        var dataType: String
        var temperature: Double?
    }

    typealias BatteryKeyInfo = SMCKeyInfo

    static let palmRestKeyCandidates: [(key: String, name: String)] = [
        ("Ts0a", "Trackpad"),
        ("Ts0b", "Trackpad Actuator"),
        ("Ts1a", "Palm Rest"),
        ("Ts0c", "Trackpad Alt"),
        ("Ts1b", "Palm Rest Alt"),
        ("Ts2a", "Palm Rest 2"),
    ]

    static let powerSupplyKeyCandidates: [(key: String, name: String)] = [
        // Apple Silicon (M1/M2/M3/M4) — confirmed on M2 MacBook Air
        ("TPMP", "Charger Proximity"),
        ("TPSP", "Power Supply Proximity"),
        // Intel / older Apple Silicon fallbacks
        ("Tp0S", "Charger Proximity"),
        ("TpFP", "Power Supply Proximity"),
        ("TpFS", "Power Supply"),
        ("TpHS", "Power Supply Heatsink"),
        ("TpLS", "Power Supply Left"),
        ("TpRS", "Power Supply Right"),
        ("TACL", "AC Left"),
        ("TACR", "AC Right"),
        ("TM0P", "MagSafe Proximity"),
        ("TM0S", "MagSafe Surface"),
    ]

    static let thunderboltKeyCandidates: [(key: String, name: String)] = [
        // Apple Silicon (M1/M2/M3/M4) — confirmed on M2 MacBook Air
        ("TIOP", "Thunderbolt Proximity"),
        // Intel / older models
        ("TTD0", "Thunderbolt Proximity"),
        ("TTLD", "Thunderbolt Left"),
        ("TTHD", "Thunderbolt Right"),
        ("TsTP", "Thunderbolt Proximity"),
    ]

    static func smcKeyDiagnostics(candidates: [(key: String, name: String)]) -> [SMCKeyInfo] {
        guard let smc = getSMC() else { return [] }
        return candidates.map { candidate in
            if let (type, _, _) = smc.debugKey(key: candidate.key) {
                let temp = smc.readTemperature(key: candidate.key)
                        ?? smc.readTemperatureForced(key: candidate.key)
                let displayType = type.trimmingCharacters(in: .init(charactersIn: "\0")).isEmpty ? "flt*" : type
                return SMCKeyInfo(key: candidate.key, name: candidate.name,
                                  dataType: displayType, temperature: temp)
            }
            return SMCKeyInfo(key: candidate.key, name: candidate.name,
                              dataType: "---", temperature: nil)
        }
    }

    static func batteryKeyDiagnostics() -> [SMCKeyInfo] {
        smcKeyDiagnostics(candidates: batteryKeyCandidates)
    }

    private static func discoverBatterySensors() -> [ThermalSensor] {
        guard let smc = getSMC() else { return [] }
        var seen = Set<String>()
        var result: [ThermalSensor] = []
        for candidate in batteryKeyCandidates {
            guard !seen.contains(candidate.name) else { continue }
            guard let temp = smc.readTemperature(key: candidate.key)
                             ?? smc.readTemperatureForced(key: candidate.key),
                  temp > 0, temp < 80 else { continue }
            seen.insert(candidate.name)
            result.append(ThermalSensor(
                key: candidate.key,
                name: candidate.name,
                category: .battery,
                temperature: temp
            ))
        }
        return result
    }

    /// Reads power supply / charger proximity sensors from the curated candidate list.
    private static func discoverPowerSupplySensors() -> [ThermalSensor] {
        guard let smc = getSMC() else { return [] }
        var result: [ThermalSensor] = []
        var seenNames = Set<String>()
        for candidate in powerSupplyKeyCandidates {
            guard !seenNames.contains(candidate.name) else { continue }
            guard let temp = smc.readTemperature(key: candidate.key)
                             ?? smc.readTemperatureForced(key: candidate.key),
                  temp > 0, temp < 100 else { continue }
            seenNames.insert(candidate.name)
            result.append(ThermalSensor(key: candidate.key, name: candidate.name,
                                        category: .powerSupply, temperature: temp))
        }
        return result
    }

    /// Reads Thunderbolt / USB-C port temperature sensors from the curated candidate list.
    private static func discoverThunderboltSensors() -> [ThermalSensor] {
        guard let smc = getSMC() else { return [] }
        var result: [ThermalSensor] = []
        var seenNames = Set<String>()
        for candidate in thunderboltKeyCandidates {
            guard !seenNames.contains(candidate.name) else { continue }
            guard let temp = smc.readTemperature(key: candidate.key)
                             ?? smc.readTemperatureForced(key: candidate.key),
                  temp > 0, temp < 120 else { continue }
            seenNames.insert(candidate.name)
            result.append(ThermalSensor(key: candidate.key, name: candidate.name,
                                        category: .thunderbolt, temperature: temp))
        }
        return result
    }

    private static let powerSupplyKeyNames: [String: String] = [
        "TPMP": "Charger Proximity",
        "TPSP": "Power Supply Proximity",
        "Tp0S": "Charger Proximity",
        "TpFP": "Power Supply Proximity",
        "TpFS": "Power Supply",
        "TpHS": "Power Supply Heatsink",
        "TpLS": "Power Supply Left",
        "TpRS": "Power Supply Right",
        "TACL": "AC Left",
        "TACR": "AC Right",
        "TM0P": "MagSafe Proximity",
        "TM0S": "MagSafe Surface",
    ]

    // MARK: - Storage (via URL resource values)

    static func storageInfo() -> (usedGB: Double, totalGB: Double) {
        let url = URL(fileURLWithPath: "/")
        do {
            let values = try url.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey
            ])
            let totalBytes = values.volumeTotalCapacity ?? 0
            let availableBytes = values.volumeAvailableCapacity ?? 0
            // Use decimal GB (÷ 10^9) to match System Settings and Finder
            let totalGB = Double(totalBytes) / 1_000_000_000
            let availableGB = Double(availableBytes) / 1_000_000_000
            return (usedGB: totalGB - availableGB, totalGB: totalGB)
        } catch {
            return (0, 0)
        }
    }
}
