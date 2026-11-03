require 'open3'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest+WbiSign.swift")
cache = source[/final class WbiRefreshCache.*?(?=\nextension WebRequest)/m]
abort 'FAIL: shared cancellable WBI refresh missing' unless cache
request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
token = request[/final class RequestCancellation.*?(?=\nenum WebRequest)/m]
abort 'FAIL: signing cancellation is not wired' unless request.include?('parameters: parameters, cancellation: cancellation ?? RequestCancellation())')
abort 'FAIL: signing bypasses shared timeout policy' if source.include?('AF.request(') || source.include?('URLSession.shared')
abort 'FAIL: both signing transports must use configured session' unless source.scan('WebSession.session.request(').size == 2
swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{token}
  #{cache}
  let cache = WbiRefreshCache<String>()
  let starts = Mutex(0)
  let stops = Mutex(0)
  let replies = Mutex<[String?]>([])
  let pending = Mutex<(@Sendable (String?) -> Void)?>(nil)
  let start: @Sendable (@escaping @Sendable (String?) -> Void) -> (@Sendable () -> Void) = { done in
      starts.withLock { $0 += 1 }; pending.withLock { $0 = done }
      return { stops.withLock { $0 += 1 } }
  }
  let a = RequestCancellation(), b = RequestCancellation()
  cache.load(cancellation: a, lifetime: 100, start: start) { value in replies.withLock { $0.append(value) } }
  cache.load(cancellation: b, lifetime: 100, start: start) { value in replies.withLock { $0.append(value) } }
  a.cancel()
  assert(starts.withLock { $0 } == 1 && stops.withLock { $0 } == 0)
  assert(replies.withLock { $0.count } == 1)
  pending.withLock { $0 }!("ok")
  assert(replies.withLock { $0 } == [nil, "ok"])
  let failed = WbiRefreshCache<String>()
  failed.load(cancellation: RequestCancellation(), lifetime: 100, start: start) { _ in }
  let late = pending.withLock { $0 }!
  late(nil)
  failed.load(cancellation: RequestCancellation(), lifetime: 100, start: start) { assert($0 == nil) }
  assert(starts.withLock { $0 } == 2)
  failed.clear()
  let c = RequestCancellation()
  failed.load(cancellation: c, lifetime: 100, start: start) { assert($0 == nil) }
  c.cancel()
  assert(stops.withLock { $0 } == 1)
  late("stale")
  failed.load(cancellation: RequestCancellation(), lifetime: 100, start: start) { _ in }
  assert(starts.withLock { $0 } == 4)
  pending.withLock { $0 }!("fresh")
  let cancelled = RequestCancellation(); cancelled.cancel()
  failed.load(cancellation: cancelled, lifetime: 100, start: start) { assert($0 == nil) }
  assert(starts.withLock { $0 } == 4)
  let concurrent = WbiRefreshCache<String>()
  let tokens = (0..<1000).map { _ in RequestCancellation() }
  let completions = Mutex(0)
  DispatchQueue.concurrentPerform(iterations: tokens.count) { index in
      concurrent.load(cancellation: tokens[index], lifetime: 100, start: start) { _ in
          completions.withLock { $0 += 1 }
      }
  }
  assert(starts.withLock { $0 } == 5)
  DispatchQueue.concurrentPerform(iterations: 500) { tokens[$0].cancel() }
  assert(completions.withLock { $0 } == 500)
  pending.withLock { $0 }!("shared")
  assert(completions.withLock { $0 } == 1000)
  let invalidated = WbiRefreshCache<String>()
  let oldToken = RequestCancellation(), newToken = RequestCancellation()
  let oldResults = Mutex<[String?]>([]), newResults = Mutex<[String?]>([])
  invalidated.load(cancellation: oldToken, lifetime: 100, start: start) {
      value in oldResults.withLock { $0.append(value) }
  }
  let oldReply = pending.withLock { $0 }!
  let stopsBeforeClear = stops.withLock { $0 }
  invalidated.clear()
  assert(oldResults.withLock { $0.count == 1 && $0[0] == nil })
  assert(stops.withLock { $0 } == stopsBeforeClear + 1)
  invalidated.load(cancellation: newToken, lifetime: 100, start: start) {
      value in newResults.withLock { $0.append(value) }
  }
  let newReply = pending.withLock { $0 }!
  assert(starts.withLock { $0 } == 7)
  oldReply("invalid-old-value")
  oldToken.cancel()
  assert(newResults.withLock { $0.isEmpty })
  assert(stops.withLock { $0 } == stopsBeforeClear + 1)
  newReply("valid-new-value")
  oldReply("invalid-again")
  assert(oldResults.withLock { $0.count } == 1)
  assert(newResults.withLock { $0 } == ["valid-new-value"])
  invalidated.load(cancellation: RequestCancellation(), lifetime: 100, start: start) {
      assert($0 == "valid-new-value")
  }
  assert(starts.withLock { $0 } == 7)
  print("PASS: production refresh coalescing, prompt isolated cancellation, last-waiter transport cancellation, failure cache, invalidation and stale callbacks")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: WBI lifecycle' unless status.success?

keys_cache = source[/    final class WbiKeysCache:.*?\n    }/m]
delivery = <<~SWIFT
  import Foundation
  import Synchronization
  #{token}
  #{cache}
  #{keys_cache}
  enum WebRequest {
      static let keyRefresh = WbiRefreshCache<String>()
      static let webRefresh = WbiRefreshCache<String>()
  }
  let pending = Mutex<(@Sendable (String?) -> Void)?>(nil)
  let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
  let finished = DispatchSemaphore(value: 0)
  let start: @Sendable (@escaping @Sendable (String?) -> Void) -> (@Sendable () -> Void) = { done in
      pending.withLock { $0 = done }; return {}
  }
  let keys = WbiKeysCache.shared
  let oldVersion = keys.snapshot.version
  WebRequest.keyRefresh.load(cancellation: RequestCancellation(), lifetime: 0, start: start) { value in
      entered.signal()
      assert(release.wait(timeout: .now() + 5) == .success)
      assert(!keys.update(imgKey: value!, subKey: value!, version: oldVersion))
      finished.signal()
  }
  let oldReply = pending.withLock { $0 }!
  DispatchQueue.global().async { oldReply("old") }
  assert(entered.wait(timeout: .now() + 5) == .success)
  keys.clear()
  let newVersion = keys.snapshot.version
  assert(oldVersion != newVersion)
  WebRequest.keyRefresh.load(cancellation: RequestCancellation(), lifetime: 0, start: start) { value in
      assert(keys.update(imgKey: value!, subKey: value!, version: newVersion))
  }
  pending.withLock { $0 }!("fresh")
  assert(keys.snapshot.imgKey == "fresh")
  release.signal()
  assert(finished.wait(timeout: .now() + 5) == .success)
  assert(keys.snapshot.imgKey == "fresh" && keys.snapshot.subKey == "fresh")
  print("PASS: semaphore-controlled extracted delivery -> clear -> fresh write -> old write rejected atomically; persistent key fresh")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: delivery)
puts output
abort 'FAIL: WBI persistent-cache delivery race' unless status.success?

# Compile the complete production signing path; only the HTTP transport is controlled.
signing = source.lines.reject { |line| line.match?(/^import (Alamofire|SwiftyJSON)$/) }.join
transport = <<~'SWIFT'
  typealias Parameters = [String: String]
  typealias HTTPHeaders = [String: String]
  enum HTTPMethod { case get, post }
  protocol URLConvertible { func asURL() throws -> URL }
  extension String: URLConvertible { func asURL() throws -> URL { URL(string: self)! } }
  extension URLRequest { var method: HTTPMethod { get { .get } set {} } }
  struct URLEncoding {
      static let queryString = URLEncoding()
      func encode(_ request: URLRequest, with parameters: Parameters) throws -> URLRequest {
          var request = request
          var url = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
          url.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
          request.url = url.url!
          return request
      }
  }
  enum Keys { static let userAgent = "test", referer = "test", liveReferer = "test" }
  enum RequestError: Error { case networkFail }
  struct JSON {
      let value: Any
      init(_ data: Data) { value = (try? JSONSerialization.jsonObject(with: data)) ?? NSNull() }
      init(value: Any) { self.value = value }
      subscript(key: String) -> JSON { JSON(value: (value as? [String: Any])?[key] ?? NSNull()) }
      var string: String? { value as? String }
      var int: Int? { value as? Int }
  }
  struct Response: Sendable {
      let data: Data?
      var error: RequestError? { data == nil ? .networkFail : nil }
      var result: Result<Data, RequestError> { data.map { .success($0) } ?? .failure(.networkFail) }
  }
  final class Transport: Sendable {
      let callback = Mutex<(@Sendable (Response) -> Void)?>(nil)
      let cancelled = Mutex(false)
      func validate(statusCode: Range<Int>) -> Transport { assert(statusCode == 200..<300); return self }
      func responseData(_ completion: @escaping @Sendable (Response) -> Void) -> Transport {
          callback.withLock { $0 = completion }; return self
      }
      func cancel() { cancelled.withLock { $0 = true } }
      func deliver(_ data: Data?) { callback.withLock { $0 }!(Response(data: data)) }
  }
  final class Session: Sendable {
      let tasks = Mutex<[Transport]>([])
      func request(_ url: String, headers: HTTPHeaders) -> Transport { make() }
      func request(_ request: URLRequest) -> Transport { assert(request.timeoutInterval == 10); return make() }
      func make() -> Transport { let task = Transport(); tasks.withLock { $0.append(task) }; return task }
  }
  enum WebSession { static let session = Session() }
  enum WebRequest {}
SWIFT
behavior = <<~'SWIFT'
  let results = Mutex<[String?]>([])
  let a = RequestCancellation(), b = RequestCancellation()
  for token in [a, b] {
      WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "a&中"], cancellation: token) {
          value in results.withLock { $0.append(value) }
      }
  }
  assert(WebSession.session.tasks.withLock { $0.count } == 1)
  a.cancel()
  assert(results.withLock { $0.count } == 1)
  assert(!WebSession.session.tasks.withLock { $0[0] }.cancelled.withLock { $0 })
  let keys = Data(#"{"code":0,"data":{"wbi_img":{"img_url":"https://x/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://x/4932caff0ff746eab6f01bf08b70ac45.png"}}}"#.utf8)
  WebSession.session.tasks.withLock { $0[0] }.deliver(keys)
  assert(WebSession.session.tasks.withLock { $0.count } == 2)
  let c = RequestCancellation()
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "c"], cancellation: c) {
      value in results.withLock { $0.append(value) }
  }
  assert(WebSession.session.tasks.withLock { $0.count } == 2)
  b.cancel()
  assert(results.withLock { $0.count } == 2)
  WebSession.session.tasks.withLock { $0[1] }.deliver(nil)
  assert(results.withLock { $0.count } == 3)
  assert(results.withLock { $0[2] }!.contains("w_rid="))
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "d"]) { assert($0 != nil) }
  assert(WebSession.session.tasks.withLock { $0.count } == 2)
  Thread.sleep(forTimeInterval: 5.1)
  let d = RequestCancellation()
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "d"], cancellation: d) { assert($0 == nil) }
  assert(WebSession.session.tasks.withLock { $0.count } == 3)
  d.cancel()
  assert(WebSession.session.tasks.withLock { $0[2] }.cancelled.withLock { $0 })
  WebSession.session.tasks.withLock { $0[2] }.deliver(Data(#"window._render_data_ = {"access_id":"late"}"#.utf8))
  WebRequest.WbiKeysCache.shared.clear()
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "e"]) { assert($0 == nil) }
  WebSession.session.tasks.withLock { $0[3] }.deliver(Data(#"{"code":0,"data":{}}"#.utf8))
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "f"]) { assert($0 == nil) }
  assert(WebSession.session.tasks.withLock { $0.count } == 4)
  WebRequest.WbiKeysCache.shared.clear()
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "a&中"]) { signed in
      let components = URLComponents(string: signed!)!
      assert(components.queryItems!.first { $0.name == "foo" }!.value == "a&中")
      assert(components.queryItems!.first { $0.name == "w_webid" }!.value == "web-id")
  }
  WebSession.session.tasks.withLock { $0[4] }.deliver(keys)
  WebSession.session.tasks.withLock { $0[5] }.deliver(Data(#"window._render_data_ = {"access_id":"web-id"}"#.utf8))
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "cached"]) { assert($0!.contains("w_webid=web-id")) }
  assert(WebSession.session.tasks.withLock { $0.count } == 6)
  WebRequest.WbiKeysCache.shared.clear()
  let invalidatedReplies = Mutex(0), replacementReplies = Mutex(0)
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "old"]) {
      assert($0 == nil); invalidatedReplies.withLock { $0 += 1 }
  }
  let oldNav = WebSession.session.tasks.withLock { $0[6] }
  WebRequest.WbiKeysCache.shared.clear()
  assert(invalidatedReplies.withLock { $0 } == 1)
  assert(oldNav.cancelled.withLock { $0 })
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["foo": "new"]) {
      assert($0!.contains("w_webid=replacement")); replacementReplies.withLock { $0 += 1 }
  }
  oldNav.deliver(keys)
  assert(WebRequest.WbiKeysCache.shared.snapshot.imgKey == nil)
  assert(WebSession.session.tasks.withLock { $0.count } == 8)
  assert(replacementReplies.withLock { $0 } == 0)
  WebSession.session.tasks.withLock { $0[7] }.deliver(keys)
  WebSession.session.tasks.withLock { $0[8] }.deliver(Data(#"window._render_data_ = {"access_id":"replacement"}"#.utf8))
  assert(replacementReplies.withLock { $0 } == 1)
  assert(invalidatedReplies.withLock { $0 } == 1)
  print("PASS: in-flight clear detaches old waiters, starts new nav, rejects late old keys and preserves replacement signing")
  print("PASS: complete production signing flow: nav/web single-flight, per-stage cancellation, 10s webpage timeout, optional-web failure cache, timed retry, invalid-key failure cache")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: "import Foundation\nimport Synchronization\n#{token}\n#{transport}\n#{signing}\n#{behavior}")
puts output
abort 'FAIL: production WBI signing flow' unless status.success?

# Pause only the real clear method's two-stage invalidation boundary.
window_signing = signing.sub('storage.withLock { $0 = State() }',
  'storage.withLock { $0 = State() }; clearHook.withLock { $0 }?()')
window = <<~'SWIFT'
  let clearHook = Mutex<(@Sendable () -> Void)?>(nil)
  let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
  let finished = DispatchSemaphore(value: 0)
  let results = Mutex(0)
  let keyData = Data(#"{"code":0,"data":{"wbi_img":{"img_url":"https://x/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://x/4932caff0ff746eab6f01bf08b70ac45.png"}}}"#.utf8)
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["v": "old"]) {
      assert($0 == nil); results.withLock { $0 += 1 }
  }
  clearHook.withLock { $0 = {
      entered.signal(); assert(resume.wait(timeout: .now() + 5) == .success)
  } }
  DispatchQueue.global().async { WebRequest.WbiKeysCache.shared.clear(); finished.signal() }
  assert(entered.wait(timeout: .now() + 5) == .success)
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["v": "joining"]) {
      assert($0 == nil); results.withLock { $0 += 1 }
  }
  assert(WebSession.session.tasks.withLock { $0.count } == 1)
  WebSession.session.tasks.withLock { $0[0] }.deliver(keyData)
  assert(results.withLock { $0 } == 2)
  assert(WebRequest.WbiKeysCache.shared.snapshot.imgKey == nil)
  resume.signal(); assert(finished.wait(timeout: .now() + 5) == .success)
  clearHook.withLock { $0 = nil }
  WebRequest.addWbiSign(url: "https://example.com", parameters: ["v": "fresh"]) {
      assert($0 != nil); results.withLock { $0 += 1 }
  }
  WebSession.session.tasks.withLock { $0[1] }.deliver(keyData)
  WebSession.session.tasks.withLock { $0[2] }.deliver(nil)
  assert(results.withLock { $0 } == 3)
  assert(WebRequest.WbiKeysCache.shared.snapshot.imgKey != nil)
  print("PASS: waiter joining old nav during clear cannot retag its material with a new version; fresh signing succeeds")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: "import Foundation\nimport Synchronization\n#{token}\n#{transport}\n#{window_signing}\n#{window}")
puts output
abort 'FAIL: WBI invalidation join window' unless status.success?
