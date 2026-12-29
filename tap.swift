import CoreGraphics
import Foundation
// usage: tap X Y | tap key CODE  - clicks on the Mac's screen, in points, or presses a key
let a = CommandLine.arguments
if a[1] == "key" {
  for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(a[2])!, keyDown: down)?.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: 0.1) }
} else {
  let p = CGPoint(x: Double(a[1])!, y: Double(a[2])!)
  for (type, wait) in [(CGEventType.mouseMoved, 0.2), (.leftMouseDown, 0.1), (.leftMouseUp, 0.2)] {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: wait)
  }
}
