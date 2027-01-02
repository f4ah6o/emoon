import Cocoa
import ApplicationServices
import CoreGraphics

func post(_ e: CGEvent?) { e?.post(tap: .cghidEventTap) }

func parseFlags(_ args: [String], _ idx: Int) -> CGEventFlags {
  var flags: CGEventFlags = []
  if args.count > idx {
    for f in args[idx].split(separator: ",") {
      switch f {
      case "shift": flags.insert(.maskShift)
      case "cmd": flags.insert(.maskCommand)
      case "ctrl": flags.insert(.maskControl)
      case "alt": flags.insert(.maskAlternate)
      default: break
      }
    }
  }
  return flags
}

let a = CommandLine.arguments
if a.count < 2 { print("usage: emoon-macos-input <trusted|list|activate|move|movewindow|click|drag|type|key|chord|del> ..."); exit(2) }
switch a[1] {
case "trusted":
  print("AXTrusted=\(AXIsProcessTrusted())")
case "list":
  let ownerFilter = a.count > 2 ? a[2] : nil
  let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    if let f = ownerFilter, owner != f { continue }
    let num = w[kCGWindowNumber as String] as? Int ?? 0
    let name = w[kCGWindowName as String] as? String ?? ""
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    let onscreen = w[kCGWindowIsOnscreen as String] as? Bool ?? false
    let alpha = w[kCGWindowAlpha as String] as? Double ?? 0
    let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let ownerPid = w[kCGWindowOwnerPID as String] as? Int ?? 0
    print("\(num)|\(owner)|\(name)|\(layer)|\(onscreen ? 1 : 0)|\(alpha)|\(bounds["X"] ?? 0),\(bounds["Y"] ?? 0),\(bounds["Width"] ?? 0),\(bounds["Height"] ?? 0)|\(ownerPid)")
  }
case "activate":
  let pid = Int32(a[2])!
  if let app = NSRunningApplication(processIdentifier: pid) {
    let ok = app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    print("activate=\(ok)")
  } else { print("no app") }
case "move":
  let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
  post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
case "movewindow":
  let pid = pid_t(a[2])!
  let targetX = Double(a[3])!
  let targetY = Double(a[4])!
  let minWidth = a.count > 5 ? Double(a[5])! : 0.0
  let app = AXUIElementCreateApplication(pid)
  var value: CFTypeRef?
  let copyResult = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
  var moved = false
  if copyResult == .success, let windows = value as? [AXUIElement] {
    for win in windows {
      var sizeValue: CFTypeRef?
      var size = CGSize.zero
      var widthOK = true
      if AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeValue) == .success,
         let sv = sizeValue, AXValueGetValue(sv as! AXValue, .cgSize, &size) {
        if Double(size.width) < minWidth { widthOK = false }
      }
      if !widthOK { continue }
      var point = CGPoint(x: targetX, y: targetY)
      if let pos = AXValueCreate(.cgPoint, &point) {
        let r = AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pos)
        if r == .success { moved = true; break }
      }
    }
  }
  print("moved=\(moved) trusted=\(AXIsProcessTrusted())")
  if !moved { exit(1) }
case "click":
  let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
  let src = CGEventSource(stateID: .hidSystemState)
  post(CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
  usleep(160000)
  post(CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left))
  usleep(120000)
  post(CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left))
  usleep(80000)
case "drag":
  let p1 = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
  let p2 = CGPoint(x: Double(a[4])!, y: Double(a[5])!)
  let src = CGEventSource(stateID: .hidSystemState)
  post(CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p1, mouseButton: .left))
  usleep(150000)
  post(CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: p1, mouseButton: .left))
  usleep(200000)
  for i in 1...30 {
    let t = Double(i) / 30.0
    let p = CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t)
    post(CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: p, mouseButton: .left))
    usleep(25000)
  }
  usleep(120000)
  post(CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: p2, mouseButton: .left))
  usleep(120000)
case "type":
  let text = a[2]
  let delayMs = a.count > 3 ? UInt32(a[3])! : 40
  let chars = Array(text.utf16)
  var i = 0
  while i < chars.count {
    var chunk = Array(chars[i..<(i + 1)])
    let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
    down?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
    post(down)
    let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
    up?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
    post(up)
    i += 1
    usleep(delayMs * 1000)
  }
case "key":
  let code = CGKeyCode(UInt16(a[2])!)
  let flags = parseFlags(a, 3)
  let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
  down?.flags = flags
  post(down)
  usleep(30000)
  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
  up?.flags = flags
  post(up)
  usleep(30000)
case "chord":
  let text = a[2]
  let flags = parseFlags(a, 3)
  var chars = Array(text.utf16)
  let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
  down?.flags = flags
  down?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
  post(down)
  usleep(30000)
  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
  up?.flags = flags
  up?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
  post(up)
  usleep(30000)
case "del":
  var chars: [UniChar] = [0x7f]
  let down = CGEvent(keyboardEventSource: nil, virtualKey: 51, keyDown: true)
  down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &chars)
  post(down)
  usleep(30000)
  let up = CGEvent(keyboardEventSource: nil, virtualKey: 51, keyDown: false)
  up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &chars)
  post(up)
default:
  print("unknown command")
  exit(2)
}
