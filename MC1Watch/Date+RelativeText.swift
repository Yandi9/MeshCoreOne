import Foundation

extension Date {
  /// "5 minutes ago". Draw it inside a `TimelineView`, or it stops counting while the app stays open.
  var relativeText: String {
    formatted(.relative(presentation: .named))
  }
}
