import CarPlay
import CoreLocation
import MC1Services
import SwiftUI

/// The CarPlay Nearby tab: mesh nodes with a position, closest first. Selecting one shows a
/// card with a Directions button that opens the person's navigation app on the car's screen.
///
/// It is a list because Apple gives messaging apps no map screen: CarPlay stops an app that
/// presents a map or point-of-interest template without the matching entitlement.
@MainActor
final class CarPlayNearbyTab {
  let template = CPListTemplate(title: L10n.Localizable.Carplay.Tab.nearby, sections: [])

  private let push: (CPTemplate) -> Void
  private let open: (URL) -> Void
  private var nodes: [NearbyNode] = []
  /// `nil` until the first list is shown, and while a placeholder takes its place.
  private var rows: [Row]?

  /// An older position would show distances from where the car used to be.
  private static let maximumLocationAge: TimeInterval = 300

  private static let cardSymbolPointSize: CGFloat = 60

  /// What a row shows. The list is rebuilt only when this changes, so it stays put while the car is parked.
  private struct Row: Equatable {
    let id: UUID
    let name: String
    let summary: String
  }

  /// - Parameters:
  ///   - push: Shows a template on top of this one on the car's screen.
  ///   - open: Opens a link in another app on the car's screen.
  init(push: @escaping (CPTemplate) -> Void, open: @escaping (URL) -> Void) {
    self.push = push
    self.open = open
    template.tabImage = UIImage(systemName: "mappin.and.ellipse")
    template.emptyViewTitleVariants = [L10n.Localizable.Carplay.Empty.nearby]
  }

  // MARK: - List

  func show(_ contacts: [ContactDTO], location: CLLocation?, limit: Int, now: Date = .now) {
    let origin = location.flatMap { location in
      now.timeIntervalSince(location.timestamp) <= Self.maximumLocationAge ? location.coordinate : nil
    }
    nodes = NearbyNode.nearest(in: contacts, to: origin, limit: limit)
    let newRows = nodes.map { Row(id: $0.id, name: $0.name, summary: $0.summary) }
    guard newRows != rows else { return }
    rows = newRows
    // CarPlay shows the empty text only for a list with no sections.
    template.updateSections(nodes.isEmpty ? [] : [CPListSection(items: nodes.map(item(for:)))])
  }

  func showPlaceholder(_ item: CPListItem) {
    nodes = []
    rows = nil
    template.updateSections([CPListSection(items: [item])])
  }

  private func item(for node: NearbyNode) -> CPListItem {
    let item = CPListItem(
      text: node.name,
      detailText: node.summary,
      image: UIImage(systemName: node.type.iconSystemName)
    )
    item.accessoryType = .disclosureIndicator
    item.handler = { [weak self, id = node.id] _, completion in
      // The row can be older than the node: a new position may round to the same text.
      if let self, let current = nodes.first(where: { $0.id == id }) {
        showCard(for: current)
      }
      completion()
    }
    return item
  }

  // MARK: - Card

  private func showCard(for node: NearbyNode) {
    let configuration = UIImage.SymbolConfiguration(pointSize: Self.cardSymbolPointSize)
    let symbol = UIImage(systemName: node.type.iconSystemName, withConfiguration: configuration)?
      .withTintColor(UIColor(node.type.displayColor), renderingMode: .alwaysOriginal)
    let contact = CPContact(name: node.name, image: symbol ?? UIImage())
    contact.subtitle = node.summary
    if let lastHeard = node.lastHeard {
      let time = lastHeard.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
      contact.informativeText = "\(L10n.Contacts.Contacts.Detail.lastHeard): \(time)"
    }
    contact.actions = [
      CPContactDirectionsButton { [weak self] _ in
        self?.openDirections(to: node)
      }
    ]
    push(CPContactTemplate(contact: contact))
  }

  private func openDirections(to node: NearbyNode) {
    guard let url = node.directionsURL else { return }
    open(url)
  }
}
