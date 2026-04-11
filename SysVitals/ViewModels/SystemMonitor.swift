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
    private var previousPerCoreTicks: [SystemInfoProvider.CPUTicks] = []

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        // Read static hardware info once
        stats.hardware = SystemInfoProvider.hardwareInfo()

        // Take initial CPU snapshots so first delta is meaningful
        previousCPUTicks = SystemInfoProvider.cpuTicks()
        previousPerCoreTicks = SystemInfoProvider.perCoreCPUTicks()

        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshStats()
                try? await Task.sleep(for: .seconds(1))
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

        // Per-core CPU usage
        let currentPerCoreTicks = SystemInfoProvider.perCoreCPUTicks()
        if !previousPerCoreTicks.isEmpty {
            stats.cpu.coreUsages = SystemInfoProvider.perCoreCPUUsage(
                previous: previousPerCoreTicks,
                current: currentPerCoreTicks
            )
        }
        previousPerCoreTicks = currentPerCoreTicks

        // Memory
        stats.memory.totalGB = SystemInfoProvider.totalMemoryGB
        stats.memory.usedGB = SystemInfoProvider.usedMemoryGB()
        let swap = SystemInfoProvider.swapUsage()
        stats.memory.swapUsedGB = swap.usedGB
        stats.memory.swapTotalGB = swap.totalGB

        // Storage
        let storage = SystemInfoProvider.storageInfo()
        stats.storage.totalGB = storage.totalGB
        stats.storage.usedGB = storage.usedGB

        // GPU usage via IOKit
        stats.gpu.usagePercentage = SystemInfoProvider.gpuUsage()

        // Temperatures via SMC
        stats.cpu.temperature = SystemInfoProvider.cpuTemperature()
        stats.gpu.temperature = SystemInfoProvider.gpuTemperature()

        // All thermal sensors for the detail panel
        stats.thermalSensors = SystemInfoProvider.allThermalSensors()
    }
}
