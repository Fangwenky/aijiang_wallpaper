import Foundation
import WebKit

/// 只读本地资源处理器：只允许 aijiang://stage/... 映射到舞台目录 stageDir 内的文件，
/// 以及 aijiang://stage/local-characters/<pack-id>/... 映射到用户本地角色包目录（优先预缩放缓存目录）。
/// 使用自定义 scheme 让 WebView 获得稳定同源（aijiang://stage），从而允许 WebGL 纹理上传，
/// 同时仍然只加载本地打包内容、拒绝远程 URL、目录穿越与符号链接（PLAN 7.4.1 S1 / ADR-0007）。
final class StageSchemeHandler: NSObject, WKURLSchemeHandler {
  static let scheme = "aijiang"
  static let host = "stage"
  let stageDir: URL
  let localCharactersRoot: URL?
  let localCacheRoot: URL?

  init(stageDir: URL, localCharactersRoot: URL? = nil, localCacheRoot: URL? = nil) {
    self.stageDir = stageDir.standardizedFileURL
    self.localCharactersRoot = localCharactersRoot?.standardizedFileURL
    self.localCacheRoot = localCacheRoot?.standardizedFileURL
    super.init()
  }

  private func fail(_ task: WKURLSchemeTask, _ code: Int) {
    task.didFailWithError(NSError(domain: "dev.aijiang.stage", code: code, userInfo: [NSLocalizedDescriptionKey: "stage resource not found"]))
  }

  private func serve(_ task: WKURLSchemeTask, data: Data, fileURL: URL, url: URL) {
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
    task.didReceive(response)
    task.didReceive(data)
    task.didFinish()
  }

  private func resolveLocalCharacter(relPath: String) -> URL? {
    let segs = relPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard let packId = segs.first, PackPaths.isValidID(packId) else { return nil }
    let allowedExts: Set<String> = ["png", "webp", "json"]
    let rel = segs.dropFirst().joined(separator: "/")
    guard !rel.isEmpty else { return nil }
    if let cacheRoot = localCacheRoot {
      let packCache = cacheRoot.appendingPathComponent(packId, isDirectory: true)
      if let u = PackPaths.resolveRegularFile(packDir: packCache, relativePath: rel, allowedExts: allowedExts) {
        return u
      }
    }
    if let root = localCharactersRoot {
      let packDir = root.appendingPathComponent(packId, isDirectory: true)
      if let u = PackPaths.resolveRegularFile(packDir: packDir, relativePath: rel, allowedExts: allowedExts) {
        return u
      }
    }
    return nil
  }

  func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
    guard let url = urlSchemeTask.request.url, url.scheme == Self.scheme, url.host == Self.host else {
      fail(urlSchemeTask, 403)
      return
    }
    let rawPath = url.path.removingPercentEncoding ?? url.path
    guard rawPath.hasPrefix("/"), !rawPath.contains(".."), !rawPath.contains("\0"), !rawPath.contains("\\") else {
      fail(urlSchemeTask, 403)
      return
    }
    if rawPath.hasPrefix("/local-characters/") {
      let rel = String(rawPath.dropFirst("/local-characters/".count))
      guard let fileURL = resolveLocalCharacter(relPath: rel), let data = try? Data(contentsOf: fileURL) else {
        fail(urlSchemeTask, 404)
        return
      }
      serve(urlSchemeTask, data: data, fileURL: fileURL, url: url)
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
    serve(urlSchemeTask, data: data, fileURL: fileURL, url: url)
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
