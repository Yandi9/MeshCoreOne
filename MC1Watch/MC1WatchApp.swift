import SwiftUI
import WatchConnectivity

@main
struct MC1WatchApp: App {
  /// Activated in `init()` rather than in a view task, so the session also runs when the system
  /// launches the app in the background to deliver iPhone data.
  private let phone = PhoneLink(session: WCSession.isSupported() ? WCSession.default : nil)

  init() {
    phone.activate()
  }

  var body: some Scene {
    WindowGroup {
      ContentView(phone: phone)
    }
  }
}
