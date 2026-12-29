import SwiftUI
import WidgetKit

enum MeshMapLayout {
  static let headerHeight: CGFloat = 36
  /// Around the map, so its corners follow the widget's and don't cut into Apple's attribution.
  static let mapInset: CGFloat = 6

  static func mapSize(in widgetSize: CGSize) -> CGSize {
    CGSize(
      width: max(0, widgetSize.width - 2 * mapInset),
      height: max(0, widgetSize.height - headerHeight - mapInset)
    )
  }
}

struct MeshMapView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetContentMargins) private var margins
  @Environment(\.redactionReasons) private var redactionReasons
  let entry: MeshMapEntry

  var body: some View {
    if let snapshot = entry.snapshot, let picture = entry.picture {
      VStack(spacing: 0) {
        header(for: snapshot)
          .padding(.leading, margins.leading)
          .padding(.trailing, margins.trailing)
          .frame(height: MeshMapLayout.headerHeight)
        MeshMapPictureView(snapshot: snapshot, picture: picture, date: entry.date)
          .padding([.horizontal, .bottom], MeshMapLayout.mapInset)
      }
      .privacySensitive()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(redactionReasons.isEmpty ? accessibilityLabel(for: snapshot) : String(localized: "Mesh Map"))
    } else {
      emptyState
    }
  }

  private func header(for snapshot: MeshMapSnapshot) -> some View {
    HStack(spacing: 8) {
      if family == .systemMedium {
        Text(snapshot.radioName)
        Spacer(minLength: 0)
      }
      Text("\(snapshot.nodesInRange) nodes")
        .layoutPriority(1)
      if family == .systemSmall {
        Spacer(minLength: 0)
      }
      if let distance = distanceText(for: snapshot, width: .abbreviated) {
        HStack(spacing: 3) {
          Image(systemName: "triangle.fill")
            .imageScale(.small)
            .foregroundStyle(MeshMapSnapshot.NodeKind.repeater.color)
          Text(distance)
        }
        .layoutPriority(1)
      }
    }
    .font(.subheadline.weight(.semibold))
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }

  private var emptyState: some View {
    VStack(spacing: 8) {
      Image(systemName: "antenna.radiowaves.left.and.right")
        .font(.title2)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(emptyMessage)
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
    }
    .padding(margins)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var emptyMessage: LocalizedStringKey {
    entry.snapshot == nil ? "Open MeshCore One" : "No nodes nearby"
  }

  private func accessibilityLabel(for snapshot: MeshMapSnapshot) -> String {
    var parts = [String(localized: "Mesh Map"), snapshot.radioName, String(localized: "\(snapshot.nodesInRange) nodes")]
    if let distance = distanceText(for: snapshot, width: .wide) {
      parts.append(String(localized: "Nearest repeater: \(distance)"))
    }
    return parts.formatted(.list(type: .and, width: .narrow))
  }

  private func distanceText(
    for snapshot: MeshMapSnapshot,
    width: Measurement<UnitLength>.FormatStyle.UnitWidth
  ) -> String? {
    snapshot.nearestRepeaterMeters.map {
      Measurement(value: $0, unit: UnitLength.meters).formatted(.measurement(width: width, usage: .road))
    }
  }
}

/// The map with a mark per node and one for the radio.
private struct MeshMapPictureView: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.redactionReasons) private var redactionReasons
  let snapshot: MeshMapSnapshot
  let picture: MeshMapPicture
  let date: Date

  private static let nodeDiameter: CGFloat = 9
  private static let radioDiameter: CGFloat = 12
  private static let haloDiameter: CGFloat = 28
  private static let casingWidth: CGFloat = 1.5
  private static let quietOpacity = 0.5

  var body: some View {
    Rectangle()
      .fill(.fill.tertiary)
      .overlay(alignment: .bottom) {
        // A drawing may not be redacted by itself, so a locked phone that hides private data gets the plain background.
        if redactionReasons.isEmpty {
          ZStack {
            if let map {
              Image(uiImage: map)
                .resizable()
                .widgetAccentedRenderingMode(.desaturated)
            }
            Canvas { context, _ in draw(in: context) }
          }
          .frame(width: picture.size.width, height: picture.size.height)
        }
      }
      .clipShape(ContainerRelativeShape())
  }

  /// Tinted and clear Home Screens paint the marks white, which needs the dark map.
  private var map: UIImage? {
    colorScheme == .dark || renderingMode != .fullColor ? picture.darkMap : picture.lightMap
  }

  private func draw(in context: GraphicsContext) {
    // Farthest first, so the nearest nodes end up on top.
    for (node, point) in zip(snapshot.nodes, picture.points).reversed() {
      var context = context
      context.opacity = node.isRecent(at: date) ? 1 : Self.quietOpacity
      let mark = node.kind.mark(in: Self.square(at: point, side: Self.nodeDiameter))
      context.stroke(mark, with: .color(.white), lineWidth: 2 * Self.casingWidth)
      context.fill(mark, with: .color(node.kind.color))
    }
    if snapshot.ownPosition != nil, let point = picture.points.last {
      let mark = Path(ellipseIn: Self.square(at: point, side: Self.radioDiameter))
      context.fill(Path(ellipseIn: Self.square(at: point, side: Self.haloDiameter)), with: .color(.blue.opacity(0.25)))
      context.stroke(mark, with: .color(.white), lineWidth: 4 * Self.casingWidth)
      context.fill(mark, with: .color(.blue))
    }
  }

  private static func square(at center: CGPoint, side: CGFloat) -> CGRect {
    CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
  }
}

private extension MeshMapSnapshot.NodeKind {
  /// Matches the pins on the app's own map.
  var color: Color {
    switch self {
    case .person: .blue
    case .repeater: .green
    case .room: .purple
    case .sensor: .gray
    }
  }

  /// A shape per kind, so they differ without color.
  func mark(in rect: CGRect) -> Path {
    switch self {
    case .person:
      Path(ellipseIn: rect)
    case .repeater:
      Path { path in
        path.addLines([
          CGPoint(x: rect.midX, y: rect.minY),
          CGPoint(x: rect.maxX, y: rect.maxY),
          CGPoint(x: rect.minX, y: rect.maxY)
        ])
        path.closeSubpath()
      }
    case .room:
      Path(rect)
    case .sensor:
      Path { path in
        path.addLines([
          CGPoint(x: rect.midX, y: rect.minY),
          CGPoint(x: rect.maxX, y: rect.midY),
          CGPoint(x: rect.midX, y: rect.maxY),
          CGPoint(x: rect.minX, y: rect.midY)
        ])
        path.closeSubpath()
      }
    }
  }
}
