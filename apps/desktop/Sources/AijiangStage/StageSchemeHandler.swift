import Foundation
import WebKit

/// 只读本地资源处理器：只允许 aijiang://stage/... 映射到舞台目录 stageDir 内的文件。
/// 使用自定义 scheme 让 WebView 获得稳定同源（aijiang://stage），从而允许 WebGL 纹理上传，
/// 同时仍然只加载本地打包内容、拒绝远程 URL 与目录穿越（PLAN 7.4.1 S1）。
final class StageSchemeHandler: NSObject, WKURLSchemeHandler {
  static let scheme = "aijiang"
  static let host = "stage"
  let stageDir: URL

  init(stageDir: URL) {
    self.stageDir = stageDir.standardizedFileURL
    super.init()
  }

  private func fail(_ task: WKURLSchemeTask, _ code: Int) {
    task.didFailWithError(NSError(domain: "dev.aijiang.stage", code: code, userInfo: [NSLocalizedDescriptionKey: "stage resource not found"]))
  }

  func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
    guard let url = urlSchemeTask.request.url, url.scheme == Self.scheme, url.host == Self.host else {
      fail(urlSchemeTask, 403)
      return
    }
    let rawPath = url.path.removingPercentEncoding ?? url.path
    guard rawPath.hasPrefix("/"), !rawPath.contains(".."), !rawPath.contains("\0") else {
      fail(urlSchemeTask, 403)
      return
    }
    let fileURL = stageDir.appendingPathComponent(String(rawPath.dropFirst())).standardizedFileURL
    guard fileURL.path.hasPrefix(stageDir.path + "/") else {
      fail(urlSchemeTask, 403)
      return
    }
    guard let data = try? Data(contentsOf: fileURL) else {
      fail(urlSchemeTask, 404)
      return
    }
    let ext = fileURL.pathExtension.lowercased()
    let mime: String
    switch ext {
    case "html": mime = "text/html"
    case "js": mime = "text/javascript"
    case "css": mime = "text/css"
    case "json": mime = "application/json"
    case "png": mime = "image/png"
    case "webp": mime = "image/webp"
    case "mp4": mime = "video/mp4"
    case "mov": mime = "video/quicktime"
    default: mime = "application/octet-stream"
    }
    let encoding: String? = (mime.hasPrefix("text/") || mime == "application/json") ? "utf-8" : nil
    let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: encoding)
    urlSchemeTask.didReceive(response)
    urlSchemeTask.didReceive(data)
    urlSchemeTask.didFinish()
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
