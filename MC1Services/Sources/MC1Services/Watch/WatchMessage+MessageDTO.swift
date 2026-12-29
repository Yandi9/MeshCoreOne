import Foundation
import MC1WatchShared

public extension WatchMessage {
  /// A direct or channel message as the watch shows it.
  init(_ message: MessageDTO) {
    self.init(
      id: message.id,
      text: Self.readableText(message.text),
      date: message.date,
      sender: message.isOutgoing ? nil : message.senderNodeName,
      status: message.isOutgoing ? Status(message.status) : nil
    )
  }

  /// A room message as the watch shows it.
  init(_ message: RoomMessageDTO) {
    self.init(
      id: message.id,
      text: Self.readableText(message.text),
      date: message.date,
      sender: message.isFromSelf ? nil : message.authorName,
      status: message.isFromSelf ? Status(message.status) : nil
    )
  }

  /// The words a notification would show, with mentions as names.
  private static func readableText(_ text: String) -> String {
    let body = NotificationService.arrivalBody(messageText: text)
    guard body.contains("@["), let regex = MentionUtilities.mentionRegex else { return body }
    return regex.stringByReplacingMatches(in: body, range: NSRange(body.startIndex..., in: body), withTemplate: "@$1")
  }
}

extension WatchMessage.Status {
  init(_ status: MessageStatus) {
    switch status {
    case .pending: self = .queued
    case .sending, .retrying: self = .sending
    case .sent: self = .sent
    case .delivered: self = .delivered
    case .failed: self = .failed
    }
  }
}
