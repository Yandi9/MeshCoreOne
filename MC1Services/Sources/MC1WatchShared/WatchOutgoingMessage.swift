import Foundation

/// A message written on the watch. The iPhone stores it under the same id, so it recognizes a
/// second request for the message and never sends it twice.
public struct WatchOutgoingMessage: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public let conversation: WatchConversationID
  public let text: String

  public init(id: UUID = UUID(), conversation: WatchConversationID, text: String) {
    self.id = id
    self.conversation = conversation
    self.text = text
  }
}

/// The iPhone's answer to a message from the watch.
public enum WatchSendResult: WatchConnectivityPayload, Equatable, Sendable {
  /// The iPhone has the message. Its status in the conversation tells the rest, failure included.
  case accepted
  case failed(WatchSendFailure)

  public static let payloadKey = "watchSendResult"
}

/// Why a message is not confirmed. All but `noAnswer` mean that the iPhone does not have it.
public enum WatchSendFailure: String, Codable, Sendable {
  /// The iPhone was out of reach, so nothing left the watch.
  case phoneUnreachable
  /// The message left the watch, but the iPhone did not say what became of it. It may have it.
  case noAnswer
  case radioNotConnected
  case recipientUnavailable
  case messageTooLong
  /// The iPhone does not have it and could not store it.
  case notQueued
}
