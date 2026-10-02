require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
method = source[/    static func requestJSON\(.*?\n    }/m]
error = source[/enum RequestError:.*?\n}/m]
bridge = File.read("#{root}/BilibiliLive/Extensions/MainActor+Safe.swift")
abort 'FAIL: JSON callback source missing' unless method && error
wrappers = %w[requestLikeStatus requestCoinStatus requestFavoriteStatus].map { |name|
  source[/    static func #{name}\(.*?\n    }/m] or abort "FAIL: #{name} missing"
}.join("\n")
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
      var boolValue: Bool { value as? Bool ?? false }
  }
  @MainActor final class WbiKeysCache {
      static let shared = WbiKeysCache()
      var clears = 0
      func clear() { clears += 1 }
  }
  enum WebRequest {
      enum EndPoint { static let likeStatus = "like" }
      static func requestData(method: HTTPMethod, url: String, parameters: Parameters,
                              headers: [String: String]?, noCookie: Bool, cancellation: RequestCancellation?,
                              complete: @escaping @Sendable (Result<Data, RequestError>) -> Void) {
          let payload: String
          if url == "status" { payload = #"{"code":-352,"message":"captcha"}"# }
          else if url == "like" { payload = #"{"code":0,"data":1}"# }
          else if url.contains("coins") { payload = #"{"code":0,"data":{"multiply":2}}"# }
          else if url.contains("favoured") { payload = #"{"code":0,"data":{"favoured":true}}"# }
          else { payload = #"{"code":0,"data":{"number":7}}"# }
          let data = Data(payload.utf8)
          let fail = url == "network"
          DispatchQueue.global().async { complete(fail ? .failure(.networkFail) : .success(data)) }
      }
      #{method}
      #{wrappers}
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
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      WebRequest.requestLikeStatus(aid: 1) { value in
          assert(Thread.isMainThread && value); continuation.resume()
      }
  }
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      WebRequest.requestCoinStatus(aid: 1) { value in
          assert(Thread.isMainThread && value == 2); continuation.resume()
      }
  }
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      WebRequest.requestFavoriteStatus(aid: 1) { value in
          assert(Thread.isMainThread && value); continuation.resume()
      }
  }
  print("PASS: actual Swift 6 JSON callback, background success/status/network responses delivered on MainActor")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: JSON callback concurrency regression' unless status.success?
