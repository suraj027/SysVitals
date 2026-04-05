//
//  SysVitalsApp.swift
//  SysVitals
//

import SwiftUI

@main
struct SysVitalsApp: App {
    @State private var monitor = SystemMonitor()

    var body: some Scene {
        // Main app window (dock icon + window)
        WindowGroup {
            DetailView(monitor: monitor)
        }
        .defaultSize(width: 500, height: 450)

        // Menu bar dropdown with live stats
        MenuBarExtra("SysVitals", systemImage: "gauge.medium") {
            MenuBarView(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }

    init() {
        let monitor = SystemMonitor()
        self._monitor = State(initialValue: monitor)
        monitor.startMonitoring()
    }
}
