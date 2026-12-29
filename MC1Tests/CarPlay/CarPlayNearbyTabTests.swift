import CarPlay
import CoreLocation
import Foundation
@testable import MC1
@testable import MC1Services
import MeshCore
import Testing

/// Drives the Nearby tab the way CarPlay does, with closures standing in for the car's screen.
@MainActor
struct CarPlayNearbyTabTests {
  private static let radioID = UUID()
  private static let phone = CLLocation(latitude: 18.4655, longitude: -66.1057)

  private static func contact(_ name: String, latitude: Double, heard: UInt32? = nil) -> ContactDTO {
    ContactDTO(
      id: UUID(), radioID: radioID, publicKey: Data(name.utf8), name: name,
      typeRawValue: ContactType.repeater.rawValue, flags: 0, outPathLength: 0, outPath: Data(),
      lastAdvertTimestamp: 0, latitude: latitude, longitude: -66.1057, lastModified: 0,
      lastHeardTimestamp: heard,
      nickname: nil, isBlocked: false, isMuted: false, isFavorite: false,
      lastMessageDate: nil, unreadCount: 0
    )
  }

  private static func rows(of tab: CarPlayNearbyTab) -> [CPListItem] {
    tab.template.sections.flatMap(\.items).compactMap { $0 as? CPListItem }
  }

  @Test func `lists nodes closest first and opens a card with directions`() throws {
    var pushed: [CPTemplate] = []
    let tab = CarPlayNearbyTab(push: { pushed.append($0) }, open: { _ in })
    tab.show(
      [Self.contact("Far", latitude: 18.8), Self.contact("Close", latitude: 18.5, heard: 1_800_000_000)],
      location: Self.phone,
      limit: 12
    )
    let rows = Self.rows(of: tab)
    #expect(rows.map(\.text) == ["Close", "Far"])

    let first = try #require(rows.first)
    var didComplete = false
    let select = try #require(first.handler)
    select(first) { didComplete = true }
    #expect(didComplete)
    let card = try #require(pushed.first as? CPContactTemplate).contact
    #expect(card.name == "Close")
    #expect(card.subtitle == first.detailText)
    #expect(card.informativeText?.isEmpty == false)
    #expect(card.actions?.count == 1)
    #expect(card.actions?.first is CPContactDirectionsButton)
  }

  @Test func `ignores a position from long ago`() {
    let tab = CarPlayNearbyTab(push: { _ in }, open: { _ in })
    let contacts = [Self.contact("Node", latitude: 18.5)]
    tab.show(contacts, location: Self.phone, limit: 12, now: Self.phone.timestamp.addingTimeInterval(299))
    #expect(Self.rows(of: tab).first?.detailText != ContactType.repeater.localizedName)
    tab.show(contacts, location: Self.phone, limit: 12, now: Self.phone.timestamp.addingTimeInterval(301))
    #expect(Self.rows(of: tab).first?.detailText == ContactType.repeater.localizedName)
  }

  @Test func `leaves the list alone while nothing on it changed`() throws {
    let tab = CarPlayNearbyTab(push: { _ in }, open: { _ in })
    let contacts = [Self.contact("Node", latitude: 18.5)]
    tab.show(contacts, location: Self.phone, limit: 12)
    let before = try #require(Self.rows(of: tab).first)
    tab.show(contacts, location: Self.phone, limit: 12)
    #expect(try #require(Self.rows(of: tab).first) === before)
  }

  @Test func `an empty list replaces the no-radio row`() {
    let tab = CarPlayNearbyTab(push: { _ in }, open: { _ in })
    tab.showPlaceholder(CPListItem(text: "No radio", detailText: nil))
    #expect(Self.rows(of: tab).count == 1)
    tab.show([], location: nil, limit: 12)
    #expect(tab.template.sections.isEmpty)
  }
}
