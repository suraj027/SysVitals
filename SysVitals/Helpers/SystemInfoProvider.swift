//
//  SystemInfoProvider.swift
//  SysVitals
//
//  Real system data collection using Mach APIs and FileManager.
//

import Foundation
import Darwin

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

        let pageSize = Double(vm_kernel_page_size)
        let active = Double(stats.active_count) * pageSize
        let wired = Double(stats.wire_count) * pageSize
        let compressed = Double(stats.compressor_page_count) * pageSize

        return (active + wired + compressed) / 1_073_741_824
    }

    // MARK: - Storage (via URL resource values)

    static func storageInfo() -> (usedGB: Double, totalGB: Double) {
        let url = URL(fileURLWithPath: "/")
        do {
            let values = try url.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityForImportantUsageKey
            ])
            let totalBytes = values.volumeTotalCapacity ?? 0
            let availableBytes = values.volumeAvailableCapacityForImportantUsage ?? 0
            let totalGB = Double(totalBytes) / 1_073_741_824
            let availableGB = Double(availableBytes) / 1_073_741_824
            return (usedGB: totalGB - availableGB, totalGB: totalGB)
        } catch {
            return (0, 0)
        }
    }
}
