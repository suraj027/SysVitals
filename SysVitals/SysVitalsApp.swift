//
//  SysVitalsApp.swift
//  SysVitals
//

import SwiftUI

// MARK: - Menu Bar Status Label

/// The persistent menu bar item: thermometer icon + CPU temp (top) / GPU temp (bottom).
/// Always renders exactly two Text lines to avoid conditional-view update issues in MenuBarExtra.
private struct MenuBarStatusLabel: View {
    var monitor: SystemMonitor

    private var cpuText: String {
        if let t = monitor.stats.cpu.temperature {
            return String(format: "%.0f°C", t)
        }
        return "--°C"
    }

    private var gpuText: String {
        if let t = monitor.stats.gpu.temperature {
            return String(format: "%.0f°C", t)
        }
        return "--°C"
    }

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: "thermometer.medium")
                .font(.system(size: 10))
                .frame(width: 10)

            VStack(alignment: .leading, spacing: -1) {
                Text(cpuText)
                Text(gpuText)
            }
            .font(.system(size: 1, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
        }
        .frame(height: 20, alignment: .center)
        .fixedSize()
    }
}

@main
struct SysVitalsApp: App {
    @State private var monitor = SystemMonitor()

    var body: some Scene {
        // Main app window (dock icon + window)
        WindowGroup {
            DetailView(monitor: monitor)
        }
        .defaultSize(width: 720, height: 520)

        // Menu bar dropdown with live stats
        MenuBarExtra {
            MenuBarView(monitor: monitor)
        } label: {
            MenuBarStatusLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }

    init() {
        let monitor = SystemMonitor()
        self._monitor = State(initialValue: monitor)
        monitor.startMonitoring()
    }
}
