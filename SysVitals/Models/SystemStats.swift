//
//  SystemStats.swift
//  SysVitals
//

import Foundation

struct CPUStats {
    var usagePercentage: Double = 0.0
    var temperature: Double? = nil
}

struct MemoryStats {
    var usedGB: Double = 0.0
    var totalGB: Double = 0.0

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
}
