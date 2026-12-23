import AppKit
import SwiftUI

@main
enum Main {
  @MainActor
  static func main() {
    // Answer before SwiftUI or Sparkle exists, so a script never opens the app.
    let arguments = Array(CommandLine.arguments.dropFirst())
    if let status = LimitsCommand.run(arguments: arguments, storage: .standard()) {
      exit(status)
    }
    VibePulseApp.main()
  }
}

struct VibePulseApp: App {
  @StateObject private var model = AppModel()
  @StateObject private var updaterController = UpdaterController()

  init() {
    NSApplication.shared.setActivationPolicy(.accessory)
  }

  var body: some Scene {
    MenuBarExtra {
      MenuContentView()
        .environmentObject(model)
        .environmentObject(updaterController)
    } label: {
      LimitsMenuBarLabel(
        limits: model.limits,
        spend: model.menuTotalText,
        updatePending: updaterController.pendingUpdate != nil
      )
    }
    .menuBarExtraStyle(.window)
    .windowResizability(.contentSize)

  }
}
