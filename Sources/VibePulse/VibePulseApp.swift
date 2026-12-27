import AppKit
import SwiftUI
import UsageExport

@main
struct VibePulseApp: App {
  @StateObject private var model = AppModel(exports: .standard)
  @StateObject private var updaterController = UpdaterController()

  init() {
    NSApplication.shared.setActivationPolicy(.accessory)
    // Versions through 0.10.9 left server tokens in this cache.
    URLCache.shared.removeAllCachedResponses()
  }

  var body: some Scene {
    MenuBarExtra {
      MenuContentView()
        .environmentObject(model)
        .environmentObject(updaterController)
    } label: {
      MenuBarLabelView(
        totalText: model.menuTotalText,
        updatePending: updaterController.pendingUpdate != nil
      )
    }
    .menuBarExtraStyle(.window)
    .windowResizability(.contentSize)

  }
}
