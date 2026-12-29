import Foundation
import MC1WatchShared

/// Supplies what the Apple Watch app shows. `AppState` is the live one.
@MainActor
protocol WatchDataSource: AnyObject {
  /// The radio status and chat list as they are now. Throws when they cannot be read.
  func makeWatchSnapshot() async throws -> WatchSnapshot
  /// A conversation's latest messages, or nil when the watch must not show it any more. Throws when
  /// they cannot be read, which says nothing about the conversation.
  func watchConversation(_ id: WatchConversationID) async throws -> WatchConversation?
  /// Marks a conversation read up to the last message the watch showed.
  func markReadFromWatch(_ id: WatchConversationID, through messageID: UUID) async
  /// Stores and queues a message from the watch, unless one with its id exists already.
  func sendFromWatch(_ message: WatchOutgoingMessage) async -> WatchSendResult
}

extension AppState: WatchDataSource {}
