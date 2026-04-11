//
//  MenuBarView.swift
//  SysVitals
//

import SwiftUI

struct MenuBarView: View {
    var monitor: SystemMonitor
    @State private var cpuExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SysVitals")
                .font(.headline)

            Divider()

            DisclosureGroup(isExpanded: $cpuExpanded) {
                CoreUsageList(
                    usages: monitor.stats.cpu.coreUsages,
                    levels: monitor.stats.hardware.coreLevels
                )
                .padding(.top, 4)
                .padding(.leading, 20)
            } label: {
                StatRow(
                    icon: "cpu",
                    label: "CPU",
                    value: String(format: "%.1f%%", monitor.stats.cpu.usagePercentage),
                    temperature: monitor.stats.cpu.temperature
                )
            }
            .disabled(monitor.stats.cpu.coreUsages.isEmpty)

            StatRow(
                icon: "memorychip",
                label: "RAM",
                value: String(format: "%.1f / %.0f GB", monitor.stats.memory.usedGB, monitor.stats.memory.totalGB),
                temperature: nil
            )

            if monitor.stats.memory.swapUsedGB > 0 {
                HStack {
                    Text("Swap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .leading)
                        .padding(.leading, 24)

                    Spacer()

                    Text(String(format: "%.2f / %.1f GB",
                                monitor.stats.memory.swapUsedGB,
                                monitor.stats.memory.swapTotalGB))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if let gpuUsage = monitor.stats.gpu.usagePercentage {
                StatRow(
                    icon: "display",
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

/// Reusable per-core usage list, grouped by performance level when available.
struct CoreUsageList: View {
    let usages: [Double]
    let levels: [CoreLevel]
    var labelWidth: CGFloat = 44

    private struct LevelGroup: Identifiable {
        let id: Int
        let name: String       // "" for flat (single-level / Intel)
        let coreUsages: [Double]
    }

    private var groups: [LevelGroup] {
        guard levels.count > 1 else {
            return [LevelGroup(id: 0, name: "", coreUsages: usages)]
        }
        var result: [LevelGroup] = []
        var offset = 0
        for (i, level) in levels.enumerated() {
            let end = min(offset + level.count, usages.count)
            result.append(LevelGroup(id: i, name: level.name, coreUsages: Array(usages[offset..<end])))
            offset = end
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(groups) { group in
                if !group.name.isEmpty {
                    Text(group.name.uppercased())
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, group.id > 0 ? 5 : 0)
                }
                ForEach(Array(group.coreUsages.enumerated()), id: \.offset) { i, usage in
                    HStack(spacing: 6) {
                        Text("Core \(i)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth, alignment: .leading)
                        ProgressView(value: usage, total: 100)
                            .progressViewStyle(.linear)
                        Text(String(format: "%.0f%%", usage))
                            .font(.caption)
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)
                    }
                }
            }
        }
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
