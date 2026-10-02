require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
method = source[/    static func requestJSON\(.*?\n    }/m]
parser = source[/    private static func parseJSONResponse\(.*?\n    }/m]
async_json = source.scan(/    static func requestJSON\(.*?\n    }/m).last
async_value = source[/    private static func requestJSONValue\(.*?\n    }/m]
async_model = source.scan(/    static func request<T: Decodable & SendableMetatype>\(.*?\n    }/m).last
transfer = source[/    private static func cancellableRequest<T: Sendable>\(.*?\n    }/m]
token = source[/final class RequestCancellation:.*?\n}/m]
error = source[/enum RequestError:.*?\n}/m]
bridge = File.read("#{root}/BilibiliLive/Extensions/MainActor+Safe.swift")
api_source = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")
api_models = api_source.scan(/    static func request<T: Decodable & SendableMetatype>\(.*?\n    }/m).join("\n")
abort 'FAIL: API generic request source missing' if api_models.empty?
abort 'FAIL: JSON callback source missing' unless method && error
wrappers = %w[requestLikeStatus requestCoinStatus requestFavoriteStatus].map { |name|
  source[/    static func #{name}\(.*?\n    }/m] or abort "FAIL: #{name} missing"
}.join("\n")
swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{bridge}
  #{error}
  enum HTTPMethod { case get }
  protocol ParameterEncoding { }
  struct URLEncoding: ParameterEncoding { static let `default` = URLEncoding() }
  typealias URLConvertible = String
  typealias Parameters = [String: Any]
  #{token}
  enum Logger { static func warn(_ message: String) {} }
  struct JSON {
      let value: Any
      init(_ data: Data) { value = (try? JSONSerialization.jsonObject(with: data)) ?? NSNull() }
      init(value: Any) { self.value = value }
      subscript(_ key: String) -> JSON { JSON(value: (value as? [String: Any])?[key] ?? NSNull()) }
      var intValue: Int { value as? Int ?? 0 }
      var stringValue: String { value as? String ?? "" }
      var boolValue: Bool { value as? Bool ?? false }
      func rawData() throws -> Data { try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) }
  }
  final class WbiKeysCache: Sendable {
      static let shared = WbiKeysCache()
      private let count = Mutex(0)
      var clears: Int { count.withLock { $0 } }
      func clear() { count.withLock { $0 += 1 } }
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
      #{parser}
      #{transfer}
      #{async_json}
      #{async_value}
      #{async_model}
      #{wrappers}
  }
  enum ApiRequest {
      static func requestJSON(_ url: URLConvertible, method: HTTPMethod = .get,
                              parameters: Parameters = [:], auth: Bool = true,
                              encoding: ParameterEncoding = URLEncoding.default,
                              complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil) {
          WebRequest.requestJSON(method: method, url: url, parameters: parameters) { result in
              complete?(result.map { JSON(value: ["data": $0.value]) })
          }
      }
      #{api_models}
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
  func checkAsyncRequests() async throws {
  let asyncValue = try await WebRequest.requestJSON(url: "success")
  assert(asyncValue["number"].intValue == 7)
  final class Payload: Decodable { var number: Int }
  let payload: Payload = try await WebRequest.request(url: "success")
  assert(payload.number == 7)
  do { let _: Payload = try await WebRequest.request(url: "status"); assertionFailure() }
  catch RequestError.statusFail(let code, _) { assert(code == -352) }
  catch { assertionFailure() }
  _ = try await WebRequest.requestJSON(url: "success")
  do { let _: Payload = try await WebRequest.request(url: "network"); assertionFailure() }
  catch RequestError.networkFail { }
  catch { assertionFailure() }
  do { let _: Payload = try await WebRequest.request(url: "like"); assertionFailure() }
  catch RequestError.decodeFail { }
  catch { assertionFailure() }
  let apiPayload: Payload = try await ApiRequest.request("success")
  assert(apiPayload.number == 7)
  for url in ["status", "network", "like"] {
      do { let _: Payload = try await ApiRequest.request(url); assertionFailure() }
      catch RequestError.statusFail(let code, _) { assert(url == "status" && code == -352) }
      catch RequestError.networkFail { assert(url == "network") }
      catch RequestError.decodeFail { assert(url == "like") }
      catch { assertionFailure() }
  }
  }
  try await checkAsyncRequests()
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
  print("PASS: Swift 6 JSON callbacks on MainActor and async JSON/model ownership, success/status/network/decode failures")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: JSON callback concurrency regression' unless status.success?
