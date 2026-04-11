//
//  DetailView.swift
//  SysVitals
//

import SwiftUI

// MARK: - Sidebar item

private enum SidebarItem: Hashable {
    case category(ThermalCategory)
    case diagnostics
}

// MARK: - Root

struct DetailView: View {
    var monitor: SystemMonitor
    @State private var selectedItem: SidebarItem? = .category(.all)

    var body: some View {
        NavigationSplitView {
            ThermalSidebar(
                sensors: monitor.stats.thermalSensors,
                selectedItem: $selectedItem
            )
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 210)
        } detail: {
            switch selectedItem {
            case .category(let cat):
                TemperatureDetailView(
                    allSensors: monitor.stats.thermalSensors,
                    category: cat
                )
            case .diagnostics:
                DiagnosticsView(monitor: monitor)
            case nil:
                ContentUnavailableView("Select a Category", systemImage: "thermometer.medium")
            }
        }
        .frame(minWidth: 600, minHeight: 420)
    }
}

// MARK: - Sidebar

private struct ThermalSidebar: View {
    let sensors: [ThermalSensor]
    @Binding var selectedItem: SidebarItem?

    private func count(for category: ThermalCategory) -> Int {
        category == .all
            ? sensors.count
            : sensors.filter { $0.category == category }.count
    }

    var body: some View {
        List(selection: $selectedItem) {
            Section("Temperatures") {
                ForEach(ThermalCategory.allCases) { category in
                    let n = count(for: category)
                    if n > 0 || category == .all || category == .thunderbolt {
                        Label(category.rawValue, systemImage: category.systemImage)
                            .tag(SidebarItem.category(category))
                    }
                }
            }

            Section {
                Label("Diagnostics", systemImage: "waveform.path.ecg")
                    .tag(SidebarItem.diagnostics)
            }
        }
    }
}

// MARK: - Temperature detail

private struct TemperatureDetailView: View {
    let allSensors: [ThermalSensor]
    let category: ThermalCategory
    @State private var peakTemps: [String: Double] = [:]

    private var filtered: [ThermalSensor] {
        category == .all
            ? allSensors
            : allSensors.filter { $0.category == category }
    }

    private var averageAll: Double? {
        guard !allSensors.isEmpty else { return nil }
        return allSensors.map(\.temperature).reduce(0, +) / Double(allSensors.count)
    }

    private var cpuMax: Double? {
        allSensors.filter { $0.category == .cpu }.map(\.temperature).max()
    }

    var body: some View {
        if allSensors.isEmpty {
            ContentUnavailableView(
                "No Temperature Data",
                systemImage: "thermometer.slash",
                description: Text("SMC access is required to read hardware sensor temperatures.")
            )
        } else if filtered.isEmpty {
            ContentUnavailableView(
                "No Data Available",
                systemImage: "sensor",
                description: Text("No sensors were found for this category on this Mac.")
            )
        } else {
            VStack(spacing: 0) {
                // Summary header
                HStack {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if let avg = averageAll {
                            Text("Average Computer: \(Int(avg.rounded()))°C")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let cpu = cpuMax {
                            Text("CPU: \(Int(cpu.rounded()))°C")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                Divider()

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { sensor in
                            SensorRow(
                                sensor: sensor,
                                peakFraction: peakTemps[sensor.key].map { min($0 / 100.0, 1.0) }
                            )
                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onAppear {
                    for sensor in allSensors {
                        peakTemps[sensor.key] = sensor.temperature
                    }
                }
                .onChange(of: allSensors) { _, newSensors in
                    for sensor in newSensors {
                        let existing = peakTemps[sensor.key] ?? 0
                        if sensor.temperature > existing {
                            peakTemps[sensor.key] = sensor.temperature
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Sensor row

private struct SensorRow: View {
    let sensor: ThermalSensor
    var peakFraction: Double? = nil

    private var fraction: Double {
        min(sensor.temperature / 100.0, 1.0)
    }

    private var barColor: Color {
        switch sensor.temperature {
        case ..<50:   return .green
        case 50..<65: return .yellow
        case 65..<80: return .orange
        default:      return .red
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(sensor.name)
                .font(.callout)
                .lineLimit(1)
                .frame(minWidth: 180, maxWidth: 230, alignment: .leading)

            Text(String(format: "%.0f°C", sensor.temperature))
                .font(.callout)
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(.secondary.opacity(0.12))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(barColor)
                        .frame(width: max(4, fraction * geo.size.width))
                    if let peak = peakFraction, peak > 0 {
                        Rectangle()
                            .fill(Color(white: 0.75).opacity(0.9))
                            .frame(width: 2, height: geo.size.height + 4)
                            .offset(x: max(0, min(peak * geo.size.width - 1, geo.size.width - 2)))
                    }
                }
            }
            .frame(height: 14)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }
}

// MARK: - Diagnostics (system info)

private struct DiagnosticsView: View {
    var monitor: SystemMonitor
    @State private var cpuCoresExpanded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                let hw = monitor.stats.hardware
                if !hw.modelIdentifier.isEmpty {
                    GroupBox("This Mac") {
                        VStack(alignment: .leading, spacing: 0) {
                            if !hw.displayName.isEmpty {
                                Text(hw.displayName)
                                    .font(.title3)
                                    .fontWeight(.semibold)
                                    .padding(.bottom, 10)
                            }
                            InfoRow(label: "Computer", value: hw.computerName)
                            InfoRow(label: "Chip",     value: hw.chipName)
                            InfoRow(label: "Model",    value: hw.modelIdentifier)
                            if !hw.modelYear.isEmpty {
                                InfoRow(label: "Year", value: hw.modelYear)
                            }
                            InfoRow(label: "CPU Cores", value: hw.coreDescription)
                            if hw.gpuCores > 0 {
                                InfoRow(label: "GPU Cores", value: "\(hw.gpuCores)")
                            }
                            InfoRow(label: "Memory",   value: String(format: "%.0f GB", hw.totalRAMGB))
                            InfoRow(label: "macOS",    value: hw.macOSVersion)
                        }
                        .padding(.vertical, 4)
                    }
                }

                GroupBox("CPU") {
                    VStack(spacing: 8) {
                        HStack {
                            Text(String(format: "Usage: %.1f%%", monitor.stats.cpu.usagePercentage))
                            Spacer()
                            if let temp = monitor.stats.cpu.temperature {
                                Text(String(format: "Temp: %.0f°C", temp))
                            }
                        }

                        if !monitor.stats.cpu.coreUsages.isEmpty {
                            DisclosureGroup(isExpanded: $cpuCoresExpanded) {
                                CoreUsageList(
                                    usages: monitor.stats.cpu.coreUsages,
                                    levels: monitor.stats.hardware.coreLevels,
                                    labelWidth: 50
                                )
                                .padding(.top, 4)
                            } label: {
                                Text("Per-core Usage")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                GroupBox("Memory") {
                    VStack(spacing: 6) {
                        HStack {
                            Text(String(format: "%.1f / %.0f GB (%.0f%%)",
                                        monitor.stats.memory.usedGB,
                                        monitor.stats.memory.totalGB,
                                        monitor.stats.memory.usagePercentage))
                            Spacer()
                        }
                        if monitor.stats.memory.swapUsedGB > 0 {
                            HStack {
                                Text(String(format: "Swap: %.2f / %.1f GB",
                                            monitor.stats.memory.swapUsedGB,
                                            monitor.stats.memory.swapTotalGB))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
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

                SMCDiagnosticBox(title: "Battery SMC Key Diagnostics",
                                 candidates: SystemInfoProvider.batteryKeyCandidates)
                SMCDiagnosticBox(title: "Palm Rest SMC Key Diagnostics",
                                 candidates: SystemInfoProvider.palmRestKeyCandidates)
                SMCDiagnosticBox(title: "Power Supply SMC Key Diagnostics",
                                 candidates: SystemInfoProvider.powerSupplyKeyCandidates)

                Spacer()
            }
            .padding()
        }
    }
}

// MARK: - SMC Diagnostic Box

private struct SMCDiagnosticBox: View {
    let title: String
    let candidates: [(key: String, name: String)]

    var body: some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Key") .frame(width: 50, alignment: .leading)
                    Text("Type").frame(width: 50, alignment: .leading)
                    Text("Temp").frame(width: 60, alignment: .leading)
                    Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 4)

                ForEach(SystemInfoProvider.smcKeyDiagnostics(candidates: candidates), id: \.key) { info in
                    HStack {
                        Text(info.key)
                            .frame(width: 50, alignment: .leading)
                            .foregroundStyle(info.dataType == "---" ? .tertiary : .primary)
                        Text(info.dataType)
                            .frame(width: 50, alignment: .leading)
                            .foregroundStyle(info.dataType == "---" ? .tertiary : .secondary)
                        Group {
                            if let t = info.temperature {
                                Text(String(format: "%.1f°C", t)).foregroundStyle(.green)
                            } else {
                                Text(info.dataType == "---" ? "missing" : "no decode")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .frame(width: 60, alignment: .leading)
                        Text(info.name)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .padding(.vertical, 2)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Helpers

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
            Spacer()
        }
        .font(.callout)
        .padding(.vertical, 2)
    }
}
