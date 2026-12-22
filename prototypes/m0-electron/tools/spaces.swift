// 用 SkyLight 私有 API 读写 Space（仅 M0 测试用）：spaces list | spaces active | spaces switch <index|spaceID> | spaces switch-relative <+1|-1>
import CoreGraphics
import Foundation

typealias MainConnFn = @convention(c) () -> Int32
typealias CopySpacesFn = @convention(c) (Int32, Int32, Int32) -> Unmanaged<CFArray>?
typealias GetActiveFn = @convention(c) (Int32, CFString?) -> UInt64
typealias SetSpaceFn = @convention(c) (Int32, CFString?, UInt64) -> Int32
typealias CopyDisplayUUIDFn = @convention(c) (Int32, CFString?) -> Unmanaged<CFString>?

let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
guard let h = dlopen(path, RTLD_NOW) else { print("dlopen failed: \(String(cString: dlerror()))"); exit(1) }
func sym<T>(_ name: String) -> T? {
  guard let p = dlsym(h, name) else { return nil }
  return unsafeBitCast(p, to: T.self)
}
guard let mainConn: MainConnFn = sym("SLSMainConnectionID") else { print("no SLSMainConnectionID"); exit(1) }
let cid = mainConn()
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "list"

// CGSCopyManagedDisplaySpaces 在 SkyLight 中
guard let copySpaces: CopySpacesFn = sym("SLSCopyManagedDisplaySpaces") else { print("no SLSCopyManagedDisplaySpaces"); exit(1) }
guard let spacesRaw = copySpaces(cid, 0, 0)?.takeRetainedValue() as? [[String: Any]] else { print("no spaces"); exit(1) }
let activeFn: GetActiveFn? = sym("SLSGetActiveSpace")
let setFn: SetSpaceFn? = sym("SLSManagedDisplaySetCurrentSpace")

func activeSpace(_ displayID: String) -> UInt64 {
  if let f = activeFn {
    let v = f(cid, displayID as CFString)
    if v != 0 { return v }
  }
  return 0
}

if cmd == "list" {
  for d in spacesRaw {
    let displayID = d["Display Identifier"] as? String ?? "?"
    let spaces = d["Spaces"] as? [[String: Any]] ?? []
    let cur = activeSpace(displayID)
    print("display \(displayID) current=\(cur)")
    for (i, s) in spaces.enumerated() {
      let id = s["id64"] as? UInt64 ?? 0
      let type = s["type"] as? Int ?? -1
      let title = s["ManagedSpaceID"] as? Int ?? 0
      print("  [\(i)] id=\(id) type=\(type) managed=\(title)\(id == cur ? "  <= active" : "")")
    }
  }
} else if cmd == "active" {
  for d in spacesRaw {
    let displayID = d["Display Identifier"] as? String ?? "?"
    print(displayID, activeSpace(displayID))
  }
} else if cmd == "switch" || cmd == "switch-relative" {
  guard let set = setFn else { print("no SLSManagedDisplaySetCurrentSpace"); exit(1) }
  guard let d = spacesRaw.first else { exit(1) }
  let displayID = d["Display Identifier"] as? String ?? "?"
  let spaces = d["Spaces"] as? [[String: Any]] ?? []
  let cur = activeSpace(displayID)
  let curIdx = spaces.firstIndex { ($0["id64"] as? UInt64 ?? 0) == cur } ?? 0
  let targetIdx: Int
  if cmd == "switch" {
    if args.count < 3 { print("need index"); exit(2) }
    targetIdx = Int(args[2]) ?? 0
  } else {
    let delta = Int(args[2]) ?? 1
    targetIdx = (curIdx + delta + spaces.count) % spaces.count
  }
  if targetIdx < 0 || targetIdx >= spaces.count { print("index out of range"); exit(2) }
  let target = spaces[targetIdx]["id64"] as? UInt64 ?? 0
  let rc = set(cid, displayID as CFString, target)
  print("switched from \(curIdx) to \(targetIdx) (id=\(target)) rc=\(rc)")
} else {
  print("usage: spaces list | active | switch <idx> | switch-relative <delta>")
}
