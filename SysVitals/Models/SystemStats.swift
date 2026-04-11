//
//  SystemStats.swift
//  SysVitals
//

import Foundation

// MARK: - Thermal

enum ThermalCategory: String, CaseIterable, Identifiable, Hashable {
    case all          = "All"
    case cpu          = "CPU"
    case gpu          = "GPU"
    case battery      = "Battery"
    case hardDrive    = "Hard Drive"
    case palmRest     = "Palm Rest"
    case powerSupply  = "Power Supply"
    case thunderbolt  = "Thunderbolt"
    case wireless     = "Wireless"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .all:          return "thermometer.medium"
        case .cpu:          return "cpu"
        case .gpu:          return "display"
        case .battery:      return "battery.100"
        case .hardDrive:    return "internaldrive"
        case .palmRest:     return "hand.raised"
        case .powerSupply:  return "bolt"
        case .thunderbolt:  return "bolt.horizontal"
        case .wireless:     return "wifi"
        }
    }
}

struct ThermalSensor: Identifiable, Equatable {
    var id: String { key }
    var key: String
    var name: String
    var category: ThermalCategory
    var temperature: Double
}

// MARK: -

struct CoreLevel {
    var name: String  // e.g. "Performance", "Efficiency" — from sysctl hw.perflevelN.name
    var count: Int    // physical core count for this level
}

struct HardwareInfo {
    var computerName: String = ""
    var marketingName: String = ""    // e.g. "MacBook Air"
    var modelIdentifier: String = ""  // e.g. "Mac14,2"
    var modelYear: String = ""        // e.g. "2022"
    var chipName: String = ""         // e.g. "Apple M2"
    var coreLevels: [CoreLevel] = []  // ordered P→E levels with names from sysctl
    var physicalCores: Int = 0
    var gpuCores: Int = 0             // from IOKit AGXAccelerator gpu-core-count
    var performanceCores: Int = 0     // Apple Silicon P-cores (0 if Intel/unknown)
    var efficiencyCores: Int = 0      // Apple Silicon E-cores (0 if Intel/unknown)
    var totalRAMGB: Double = 0
    var macOSVersion: String = ""     // e.g. "macOS 14.5.0"

    /// Human-readable core count, e.g. "10 (8P + 2E)" or "8".
    var coreDescription: String {
        guard physicalCores > 0 else { return "Unknown" }
        if performanceCores > 0 && efficiencyCores > 0 {
            return "\(physicalCores) (\(performanceCores)P + \(efficiencyCores)E)"
        }
        return "\(physicalCores)"
    }

    /// Best available display name — marketing name if present, else raw identifier.
    var displayName: String {
        marketingName.isEmpty ? modelIdentifier : marketingName
    }
}

struct CPUStats {
    var usagePercentage: Double = 0.0
    var temperature: Double? = nil
    var coreUsages: [Double] = []
}

struct MemoryStats {
    var usedGB: Double = 0.0
    var totalGB: Double = 0.0
    var swapUsedGB: Double = 0.0
    var swapTotalGB: Double = 0.0

    var usagePercentage: Double {
        guard totalGB > 0 else { return 0 }
        return (usedGB / totalGB) * 100
    }
}

struct GPUStats {
    var usagePercentage: Double? = nil
    var temperature: Double? = nil
}

struct StorageStats {
    var usedGB: Double = 0.0
    var totalGB: Double = 0.0

    var usagePercentage: Double {
        guard totalGB > 0 else { return 0 }
        return (usedGB / totalGB) * 100
    }

    var freeGB: Double {
        totalGB - usedGB
    }
}

struct SystemStats {
    var cpu = CPUStats()
    var memory = MemoryStats()
    var gpu = GPUStats()
    var storage = StorageStats()
    var hardware = HardwareInfo()
    var thermalSensors: [ThermalSensor] = []
}
