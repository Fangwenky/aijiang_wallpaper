import Carbon.HIToolbox
import Foundation

/// 全局快捷键（Carbon RegisterEventHotKey，无需辅助功能权限，不触发 TCC 弹窗）。
final class HotKeyManager {
  private var handlerRef: EventHandlerRef?
  private var refs: [EventHotKeyRef] = []
  var onHotKey: ((UInt32) -> Void)?

  func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> Bool {
    installHandlerIfNeeded()
    var ref: EventHotKeyRef?
    let hkID = EventHotKeyID(signature: OSType(0x41494A47), id: id) // 'AIJG'
    let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
    if status == noErr, let ref = ref {
      refs.append(ref)
      return true
    }
    return false
  }

  private func installHandlerIfNeeded() {
    guard handlerRef == nil else { return }
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let userData = Unmanaged.passUnretained(self).toOpaque()
    let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
      guard let event = event, let userData = userData else { return noErr }
      var hkID = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
      let mgr = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
      let id = hkID.id
      DispatchQueue.main.async { mgr.onHotKey?(id) }
      return noErr
    }
    InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, userData, &handlerRef)
  }

  func unregisterAll() {
    for ref in refs { UnregisterEventHotKey(ref) }
    refs.removeAll()
    if let h = handlerRef {
      RemoveEventHandler(h)
      handlerRef = nil
    }
  }

  deinit { unregisterAll() }
}
