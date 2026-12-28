import GameController
import SwiftUI

// MARK: - Physical controllers

/// The game controllers and keyboards connected, by Bluetooth or USB.
@MainActor
@Observable
final class ControllerMonitor {
    static let shared = ControllerMonitor()

    struct Device: Identifiable, Hashable {
        let id: String
        let name: String
        let symbol: String
        let battery: String?
    }

    private(set) var connected = !GCController.controllers().isEmpty
    private(set) var devices: [Device] = []
    /// The name of the controller that just connected, for a notice.
    var justConnected: String?

    private init() {
        refresh()
        let center = NotificationCenter.default
        let names: [Notification.Name] = [.GCControllerDidConnect, .GCControllerDidDisconnect,
                                          .GCKeyboardDidConnect, .GCKeyboardDidDisconnect]
        for name in names {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let connected = note.name == .GCControllerDidConnect
                    ? (note.object as? GCController).map { $0.vendorName ?? "Controle" } : nil
                MainActor.assumeIsolated {
                    let monitor = ControllerMonitor.shared
                    monitor.refresh()
                    if let connected { monitor.justConnected = connected }
                }
            }
        }
    }

    func refresh() {
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil || $0.microGamepad != nil }
        connected = !pads.isEmpty
        var list = pads.enumerated().map { index, controller in
            Device(id: "pad\(index)\(controller.vendorName ?? "")",
                   name: controller.vendorName ?? "Controle",
                   symbol: Self.symbol(for: controller),
                   battery: Self.battery(controller.battery))
        }
        if GCKeyboard.coalesced != nil {
            list.append(Device(id: "keyboard", name: String(localized: "Teclado"), symbol: "keyboard", battery: nil))
        }
        devices = list
        #if DEBUG
        // Development aid: EMBER_PAD=1 acts as if one were connected.
        if ProcessInfo.processInfo.environment["EMBER_PAD"] == "1" { connected = true }
        #endif
    }

    private static func symbol(for controller: GCController) -> String {
        let category = controller.productCategory.lowercased()
        if category.contains("dualsense") || category.contains("dualshock") || category.contains("playstation") {
            return "logo.playstation"
        }
        if category.contains("xbox") { return "logo.xbox" }
        return "gamecontroller.fill"
    }

    private static func battery(_ battery: GCDeviceBattery?) -> String? {
        guard let battery, battery.batteryState != .unknown else { return nil }
        let level = "\(Int(battery.batteryLevel * 100))%"
        return battery.batteryState == .charging ? "\(level) · carregando" : level
    }
}
