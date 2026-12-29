import CoreLocation
import Foundation
@testable import MC1
@testable import MC1Services
import MeshCore
import Testing

/// The CarPlay Nearby tab lists located nodes by distance and direction from the phone.
struct NearbyNodeTests {
  private static let radioID = UUID()
  /// San Juan, Puerto Rico.
  private static let origin = CLLocationCoordinate2D(latitude: 18.4655, longitude: -66.1057)

  private static func contact(
    _ name: String,
    latitude: Double,
    longitude: Double,
    type: ContactType = .repeater,
    heard: UInt32? = nil,
    isBlocked: Bool = false
  ) -> ContactDTO {
    ContactDTO(
      id: UUID(), radioID: radioID, publicKey: Data(name.utf8), name: name,
      typeRawValue: type.rawValue, flags: 0, outPathLength: 0, outPath: Data(),
      lastAdvertTimestamp: 0, latitude: latitude, longitude: longitude, lastModified: 0,
      lastHeardTimestamp: heard,
      nickname: nil, isBlocked: isBlocked, isMuted: false, isFavorite: false,
      lastMessageDate: nil, unreadCount: 0
    )
  }

  // MARK: - Choosing and ordering

  @Test func `lists the closest nodes first and keeps to the limit`() {
    let contacts = [
      Self.contact("Ponce", latitude: 18.0111, longitude: -66.6141),
      Self.contact("Bayamon", latitude: 18.3985, longitude: -66.1557),
      Self.contact("Caguas", latitude: 18.2341, longitude: -66.0485)
    ]
    #expect(NearbyNode.nearest(in: contacts, to: Self.origin, limit: 10).map(\.name) == ["Bayamon", "Caguas", "Ponce"])
    #expect(NearbyNode.nearest(in: contacts, to: Self.origin, limit: 2).map(\.name) == ["Bayamon", "Caguas"])
    #expect(NearbyNode.nearest(in: contacts, to: Self.origin, limit: 0).isEmpty)
  }

  @Test func `leaves out blocked nodes and nodes without a position`() {
    let contacts = [
      Self.contact("No position", latitude: 0, longitude: 0),
      Self.contact("Blocked", latitude: 18.4, longitude: -66.1, isBlocked: true),
      Self.contact("Shown", latitude: 18.4, longitude: -66.1)
    ]
    #expect(NearbyNode.nearest(in: contacts, to: Self.origin, limit: 10).map(\.name) == ["Shown"])
  }

  @Test func `lists the most recently heard first while the phone's position is unknown`() {
    let contacts = [
      Self.contact("Never", latitude: 18.4, longitude: -66.1),
      Self.contact("Old", latitude: 18.4, longitude: -66.1, heard: 1000),
      Self.contact("New", latitude: 18.0, longitude: -66.6, heard: 2000)
    ]
    let nodes = NearbyNode.nearest(in: contacts, to: nil, limit: 10)
    #expect(nodes.map(\.name) == ["New", "Old", "Never"])
    #expect(nodes.allSatisfy { $0.offset == nil })
    #expect(nodes.last?.lastHeard == nil)
  }

  // MARK: - Text

  @Test func `shows distance, direction and kind`() throws {
    let node = try #require(NearbyNode.nearest(
      in: [Self.contact("North", latitude: 18.6455, longitude: -66.1057)],
      to: Self.origin,
      limit: 1
    ).first)
    let offset = try #require(node.offset)
    #expect(abs(offset.meters - 19930) < 100)
    #expect(offset.direction == .north)
    #expect(node.summary.hasSuffix(" \(CompassDirection.north.abbreviation) · \(ContactType.repeater.localizedName)"))
  }

  @Test func `drops the direction next to a node and the distance when it is unknown`() throws {
    let contact = Self.contact("Here", latitude: Self.origin.latitude, longitude: Self.origin.longitude, type: .chat)
    let here = try #require(NearbyNode.nearest(in: [contact], to: Self.origin, limit: 1).first)
    let parts = here.summary.components(separatedBy: " · ")
    #expect(parts.count == 2)
    #expect(!CompassDirection.allCases.contains { parts[0].hasSuffix(" \($0.abbreviation)") })

    let unknown = try #require(NearbyNode.nearest(in: [contact], to: nil, limit: 1).first)
    #expect(unknown.summary == ContactType.chat.localizedName)
  }

  @Test func `directions use a decimal point and never an exponent`() throws {
    let node = NearbyNode(contact: Self.contact("Tiny", latitude: 0.00001, longitude: -66.5), origin: nil)
    #expect(try #require(node.directionsURL).absoluteString == "maps://?daddr=0.000010,-66.500000&dirflg=d")
  }

  // MARK: - Compass

  @Test(arguments: [
    (0.0, CompassDirection.north), (22.4, .north), (22.6, .northEast), (90, .east), (135, .southEast),
    (180, .south), (-180, .south), (-135, .southWest), (-90, .west), (-45, .northWest), (-22.4, .north), (359, .north)
  ])
  func `rounds a bearing to the closest direction`(degrees: Double, expected: CompassDirection) {
    #expect(CompassDirection(degrees: degrees) == expected)
  }

  @Test func `points the short way across the 180th meridian`() {
    let fiji = CLLocationCoordinate2D(latitude: -17, longitude: 179.5)
    let east = CLLocationCoordinate2D(latitude: -17, longitude: -179.5)
    #expect(CompassDirection(from: fiji, to: east) == .east)
    #expect(CompassDirection(from: east, to: fiji) == .west)
  }
}
