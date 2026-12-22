import Foundation
import UserNotifications

/// 可选系统通知（默认关闭，仅在设置里显式开启时请求授权；拒绝或不可用不影响气泡提醒）。
/// 仅在应用以 .app 包运行（有 bundle identifier）时可用，避免命令行裸跑触发 UNUserNotificationCenter 异常。
final class SystemNotifier: NSObject, UNUserNotificationCenterDelegate {
  enum Status: String {
    case unknown
    case notDetermined
    case authorized
    case denied
    case unsupported
  }

  private(set) var status: Status = .unknown
  private var didConfigureDelegate = false
  var onStatusChange: ((Status) -> Void)?

  var available: Bool { Bundle.main.bundleIdentifier != nil }

  var isAuthorized: Bool {
    status == .authorized
  }

  func configure() {
    guard available else {
      status = .unsupported
      return
    }
    let center = UNUserNotificationCenter.current()
    if !didConfigureDelegate {
      center.delegate = self
      didConfigureDelegate = true
    }
    refreshStatus()
  }

  func refreshStatus(completion: (() -> Void)? = nil) {
    guard available else {
      status = .unsupported
      completion?()
      return
    }
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      let mapped: Status
      switch settings.authorizationStatus {
      case .notDetermined: mapped = .notDetermined
      case .denied: mapped = .denied
      case .authorized: mapped = .authorized
      case .provisional: mapped = .authorized
      case .ephemeral: mapped = .authorized
      @unknown default: mapped = .notDetermined
      }
      DispatchQueue.main.async {
        self?.status = mapped
        self?.onStatusChange?(mapped)
        completion?()
      }
    }
  }

  /// 请求授权（只在用户首次开启系统通知开关时调用一次）。
  func requestAuthorization(completion: @escaping (Status) -> Void) {
    guard available else {
      status = .unsupported
      completion(.unsupported)
      return
    }
    let center = UNUserNotificationCenter.current()
    if !didConfigureDelegate {
      center.delegate = self
      didConfigureDelegate = true
    }
    center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
      let mapped: Status = granted ? .authorized : .denied
      DispatchQueue.main.async {
        self?.status = mapped
        self?.onStatusChange?(mapped)
        completion(mapped)
      }
    }
  }

  /// 发送即时本地通知（未授权/不可用时静默跳过）。
  @discardableResult
  func notify(title: String, body: String, now: Date = Date()) -> Bool {
    guard isAuthorized, available else { return false }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    let request = UNNotificationRequest(identifier: "aijiang-schedule-\(Int(now.timeIntervalSince1970 * 1000))", content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { _ in }
    return true
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }
}
