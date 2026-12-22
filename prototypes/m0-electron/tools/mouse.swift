// 光标工具：mouse warp x y | mouse pos | mouse click x y | mouse move x y
import CoreGraphics
import Foundation

let a = CommandLine.arguments
func pos() -> CGPoint { return CGEvent(source: nil)?.location ?? .zero }
if a.count >= 2 && a[1] == "pos" {
  let p = pos()
  print("\(Int(p.x)) \(Int(p.y))")
} else if a.count >= 4 && a[1] == "warp" {
  let x = Double(a[2])!, y = Double(a[3])!
  CGWarpMouseCursorPosition(CGPoint(x: x, y: y))
  CGAssociateMouseAndMouseCursorPosition(1)
  let p = pos()
  print("\(Int(p.x)) \(Int(p.y))")
} else if a.count >= 4 && (a[1] == "click" || a[1] == "move") {
  let x = Double(a[2])!, y = Double(a[3])!
  let preflight = CGPreflightPostEventAccess()
  print("preflightPostEvent=\(preflight)")
  if a[1] == "move" {
    if let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left) {
      ev.post(tap: .cghidEventTap)
    }
  } else {
    if let d = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left),
       let u = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left) {
      d.post(tap: .cghidEventTap)
      usleep(40000)
      u.post(tap: .cghidEventTap)
    }
  }
  let p = pos()
  print("\(Int(p.x)) \(Int(p.y))")
} else {
  print("usage: mouse pos | mouse warp x y | mouse click x y | mouse move x y")
}
