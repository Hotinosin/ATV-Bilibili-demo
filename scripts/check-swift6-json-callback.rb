require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
method = source[/    static func requestJSON\(.*?\n    }/m]
error = source[/enum RequestError:.*?\n}/m]
bridge = File.read("#{root}/BilibiliLive/Extensions/MainActor+Safe.swift")
abort 'FAIL: JSON callback source missing' unless method && error
swift = <<~SWIFT
  import Foundation
  #{bridge}
  #{error}
  enum HTTPMethod { case get }
  typealias URLConvertible = String
  typealias Parameters = [String: Any]
  final class RequestCancellation: Sendable {}
  enum Logger { static func warn(_ message: String) {} }
  struct JSON {
      let value: Any
      init(_ data: Data) { value = (try? JSONSerialization.jsonObject(with: data)) as Any }
      init(value: Any) { self.value = value }
      subscript(_ key: String) -> JSON { JSON(value: (value as? [String: Any])?[key] as Any) }
      var intValue: Int { value as? Int ?? 0 }
      var stringValue: String { value as? String ?? "" }
  }
  @MainActor final class WbiKeysCache {
      static let shared = WbiKeysCache()
      var clears = 0
      func clear() { clears += 1 }
  }
  enum WebRequest {
      static func requestData(method: HTTPMethod, url: String, parameters: Parameters,
                              headers: [String: String]?, noCookie: Bool, cancellation: RequestCancellation?,
                              complete: @escaping @Sendable (Result<Data, RequestError>) -> Void) {
          let data = Data((url == "status" ? #"{"code":-352,"message":"captcha"}"# : #"{"code":0,"data":{"number":7}}"#).utf8)
          let fail = url == "network"
          DispatchQueue.global().async { complete(fail ? .failure(.networkFail) : .success(data)) }
      }
      #{method}
  }
  for url in ["success", "status", "network"] {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          WebRequest.requestJSON(url: url) { result in
              assert(Thread.isMainThread)
              switch (url, result) {
              case ("success", .success(let json)): assert(json["number"].intValue == 7)
              case ("status", .failure(.statusFail(let code, let message))): assert(code == -352 && message == "captcha")
              case ("network", .failure(.networkFail)): break
              default: assertionFailure("Wrong JSON callback result")
              }
              continuation.resume()
          }
      }
  }
  assert(WbiKeysCache.shared.clears == 1)
  print("PASS: actual Swift 6 JSON callback, background success/status/network responses delivered on MainActor")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: JSON callback concurrency regression' unless status.success?
