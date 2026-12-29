import Foundation

extension Date {
  /// "5 minutes ago". Draw it inside a `TimelineView`, or it stops counting while the app stays open.
  var relativeText: String {
    formatted(.relative(presentation: .named))
  }

  /// "14:05" for today, "Dec 27, 14:05" before that.
  var messageTimeText: String {
    let time = Date.FormatStyle.dateTime.hour().minute()
    return formatted(Calendar.current.isDateInToday(self) ? time : time.month(.abbreviated).day())
  }
}
