//
//  MenuBarView.swift
//  SysVitals
//

import SwiftUI

struct MenuBarView: View {
    var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SysVitals")
                .font(.headline)

            Divider()

            StatRow(
                icon: "cpu",
                label: "CPU",
                value: String(format: "%.1f%%", monitor.stats.cpu.usagePercentage),
                temperature: monitor.stats.cpu.temperature
            )

            StatRow(
                icon: "memorychip",
                label: "RAM",
                value: String(format: "%.1f / %.0f GB", monitor.stats.memory.usedGB, monitor.stats.memory.totalGB),
                temperature: nil
            )

            if let gpuUsage = monitor.stats.gpu.usagePercentage {
                StatRow(
                    icon: "gpu",
                    label: "GPU",
                    value: String(format: "%.1f%%", gpuUsage),
                    temperature: monitor.stats.gpu.temperature
                )
            }

            StatRow(
                icon: "internaldrive",
                label: "Storage",
                value: String(format: "%.0f / %.0f GB", monitor.stats.storage.usedGB, monitor.stats.storage.totalGB),
                temperature: nil
            )

            Divider()

            Button("Show Main Window") {
                NSApplication.shared.activate()
            }

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding()
        .frame(width: 280)
    }
}

struct StatRow: View {
    let icon: String
    let label: String
    let value: String
    let temperature: Double?

    var body: some View {
        HStack {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(.secondary)

            Text(label)
                .frame(width: 60, alignment: .leading)

            Spacer()

            Text(value)
                .monospacedDigit()
                .foregroundStyle(.primary)

            if let temp = temperature {
                Text(String(format: "%.0f°C", temp))
                    .monospacedDigit()
                    .foregroundStyle(.orange)
                    .frame(width: 40, alignment: .trailing)
            }
        }
    }
}
