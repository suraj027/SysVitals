//
//  SystemMonitor.swift
//  SysVitals
//

import Foundation
import Observation

@Observable
final class SystemMonitor {
    var stats = SystemStats()
    var isMonitoring = false

    private var monitorTask: Task<Void, Never>?
    private var previousCPUTicks: SystemInfoProvider.CPUTicks?

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        // Take initial CPU snapshot so first delta is meaningful
        previousCPUTicks = SystemInfoProvider.cpuTicks()

        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshStats()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopMonitoring() {
        isMonitoring = false
        monitorTask?.cancel()
        monitorTask = nil
    }

    private func refreshStats() {
        // CPU usage (delta between two tick snapshots)
        let currentTicks = SystemInfoProvider.cpuTicks()
        if let prev = previousCPUTicks {
            stats.cpu.usagePercentage = SystemInfoProvider.cpuUsage(
                previous: prev,
                current: currentTicks
            )
        }
        previousCPUTicks = currentTicks

        // Memory
        stats.memory.totalGB = SystemInfoProvider.totalMemoryGB
        stats.memory.usedGB = SystemInfoProvider.usedMemoryGB()

        // Storage
        let storage = SystemInfoProvider.storageInfo()
        stats.storage.totalGB = storage.totalGB
        stats.storage.usedGB = storage.usedGB

        // GPU & temperatures — not available via public APIs in sandbox
        stats.cpu.temperature = nil
        stats.gpu.usagePercentage = nil
        stats.gpu.temperature = nil
    }
}
