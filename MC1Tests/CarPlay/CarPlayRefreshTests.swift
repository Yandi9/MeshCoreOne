@testable import MC1
@testable import MC1Services
import SwiftUI
import Testing
import UserNotifications

/// During a drive the phone app is in the background while the CarPlay lists are on screen.
@MainActor
struct CarPlayRefreshTests {
  private func makeAppState() throws -> AppState {
    try AppState(modelContainer: PersistenceStore.createContainer(inMemory: true))
  }

  @Test func `changes reach the car while the phone app is in the background`() throws {
    let appState = try makeAppState()
    appState.scenePhaseOverride = .background
    let phoneConversations = appState.conversationsVersion
    let phoneContacts = appState.contactsVersion
    let carConversations = appState.conversationsRevision
    let carContacts = appState.contactsRevision

    appState.refreshConversations()
    appState.noteContactsChanged()

    #expect(appState.conversationsVersion == phoneConversations)
    #expect(appState.contactsVersion == phoneContacts)
    #expect(appState.conversationsRevision == carConversations + 1)
    #expect(appState.contactsRevision == carContacts + 1)

    // Coming back to the phone is not another change for the car.
    appState.scenePhaseOverride = .active
    appState.flushDeferredViewRefreshes()
    #expect(appState.conversationsVersion == phoneConversations + 1)
    #expect(appState.contactsVersion == phoneContacts + 1)
    #expect(appState.conversationsRevision == carConversations + 1)
    #expect(appState.contactsRevision == carContacts + 1)
  }

  @Test func `a restored backup refreshes the car lists`() throws {
    let appState = try makeAppState()
    let conversations = appState.conversationsRevision
    let contacts = appState.contactsRevision
    appState.notifyDataRestored()
    #expect(appState.conversationsRevision == conversations + 1)
    #expect(appState.contactsRevision == contacts + 1)
  }

  @Test func `notification permission covers the car`() {
    #expect(NotificationService.authorizationOptions == [.alert, .sound, .badge, .carPlay])
  }
}
