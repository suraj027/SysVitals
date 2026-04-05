//
//  DetailView.swift
//  SysVitals
//

import SwiftUI

struct DetailView: View {
    var monitor: SystemMonitor

    var body: some View {
        VStack(spacing: 20) {
            Text("System Details")
                .font(.title)

            GroupBox("CPU") {
                HStack {
                    Text(String(format: "Usage: %.1f%%", monitor.stats.cpu.usagePercentage))
                    Spacer()
                    if let temp = monitor.stats.cpu.temperature {
                        Text(String(format: "Temp: %.0f°C", temp))
                    }
                }
                .padding(.vertical, 4)
            }

            GroupBox("Memory") {
                HStack {
                    Text(String(format: "%.1f / %.0f GB (%.0f%%)",
                                monitor.stats.memory.usedGB,
                                monitor.stats.memory.totalGB,
                                monitor.stats.memory.usagePercentage))
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            if let gpuUsage = monitor.stats.gpu.usagePercentage {
                GroupBox("GPU") {
                    HStack {
                        Text(String(format: "Usage: %.1f%%", gpuUsage))
                        Spacer()
                        if let temp = monitor.stats.gpu.temperature {
                            Text(String(format: "Temp: %.0f°C", temp))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            GroupBox("Storage") {
                HStack {
                    Text(String(format: "%.0f / %.0f GB (%.0f%% used)",
                                monitor.stats.storage.usedGB,
                                monitor.stats.storage.totalGB,
                                monitor.stats.storage.usagePercentage))
                    Spacer()
                    Text(String(format: "%.0f GB free", monitor.stats.storage.freeGB))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Spacer()
        }
        .padding()
        .frame(minWidth: 400, minHeight: 350)
    }
}
