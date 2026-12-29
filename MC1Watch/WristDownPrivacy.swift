import SwiftUI

/// The Always On display keeps drawing the app while the wrist is down, where others can read it.
private struct WristDownPrivacy: ViewModifier {
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  func body(content: Content) -> some View {
    content
      .privacySensitive()
      .redacted(reason: isLuminanceReduced ? .privacy : [])
  }
}

extension View {
  /// Covers names and message text while the wrist is down.
  func hiddenWhileWristIsDown() -> some View {
    modifier(WristDownPrivacy())
  }
}
