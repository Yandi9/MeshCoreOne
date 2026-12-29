import CoreGraphics
import Foundation
// usage: tap X Y  - clicks there on the Mac's screen, in points
let a = CommandLine.arguments.compactMap(Double.init), p = CGPoint(x: a[0], y: a[1])
for (type, wait) in [(CGEventType.mouseMoved, 0.2), (.leftMouseDown, 0.1), (.leftMouseUp, 0.1)] {
  CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
  Thread.sleep(forTimeInterval: wait)
}
