require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
request_path = "#{root}/BilibiliLive/Request/WebRequest+VideoQuickActions.swift"
abort 'FAIL: account-scoped video action requests are missing' unless File.exist?(request_path)
requests = File.read(request_path).sub("import Alamofire\n", '')
web = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
api = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")
web_parser = web[/    private static func parseJSONResponse\(.*?\n    }/m]
web_csrf = web[/        var parameters = parameters\n        if method != \.get \{.*?\n        \}/m]
api_code_guard = api[/                guard json\["code"\].type == .number,.*?\n                }/m]
abort 'FAIL: missing production response validation or CSRF injection' unless web_parser && web_csrf && api_code_guard
api_code_guard = api_code_guard.sub(/                    complete\?\(.*\)\n                    return/, '                    throw RequestError.decodeFail(message: "invalid business code")')
json_source = Dir["/tmp/atv-audit-sourcepackages/checkouts/SwiftyJSON/Source/SwiftyJSON/SwiftyJSON.swift",
                  "#{Dir.home}/Library/Developer/Xcode/DerivedData/*/SourcePackages/checkouts/SwiftyJSON/Source/SwiftyJSON/SwiftyJSON.swift"].first
abort 'FAIL: resolve project SwiftyJSON dependency first' unless json_source
swift = <<~SWIFT
  import Foundation
  import SwiftyJSON
  typealias Parameters = [String: Any]
  enum HTTPMethod { case get, post }
  enum RequestError: Error { case statusFail(code: Int, message: String), decodeFail(message: String), networkFail }
  final class RequestCancellation: @unchecked Sendable {
      private let lock = NSLock()
      private var cancelled = false
      var isCancelled: Bool { lock.withLock { cancelled } }
      func cancel() { lock.withLock { cancelled = true } }
  }
  enum Logger { static func warn(_ message: String) {} }
  struct WbiKeysCache { static let shared = WbiKeysCache(); func clear() {} }
  struct LoginToken: Equatable, Sendable { let mid: Int; let accessToken: String }
  struct ToViewData: Decodable { let aid: Int }
  @MainActor final class AccountManager {
      struct Account { let token: LoginToken; var profile: Profile { Profile(mid: token.mid) } }
      struct Profile { let mid: Int }
      static let shared = AccountManager()
      static let didUpdateNotification = Notification.Name("account.changed")
      var activeAccount: Account? = Account(token: LoginToken(mid: 1, accessToken: "A"))
      func switchTo(_ mid: Int) {
          activeAccount = Account(token: LoginToken(mid: mid, accessToken: mid == 1 ? "A" : "B"))
          NotificationCenter.default.post(name: Self.didUpdateNotification, object: nil)
      }
  }
  @MainActor final class CookieHandler {
      static let shared = CookieHandler()
      var csrfToken = "csrf"
      func csrf() -> String? { csrfToken }
      func getCookie(forURL: String) -> [HTTPCookie] {
          [HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "bili_jct", .value: csrfToken])!]
      }
  }
  enum NoCookieSession { static let session = 1 }
  @MainActor enum Transport {
      struct Call {
          let url: String; let method: HTTPMethod; let parameters: Parameters
          let headers: [String: String]?; let noCookie: Bool; let cancellation: RequestCancellation?
      }
      static var calls: [Call] = []
      static var pending: [(Result<Data, RequestError>) -> Void] = []
      static func reply(_ body: String = #"{"code":0,"data":null}"#) {
          pending.removeFirst()(.success(Data(body.utf8)))
      }
      static func fail() { pending.removeFirst()(.failure(.networkFail)) }
  }
  @MainActor enum WebRequest {
      static func requestJSON(method: HTTPMethod = .get, url: String, parameters: Parameters = [:],
                              headers: [String: String]? = nil, noCookie: Bool = false,
                              cancellation: RequestCancellation? = nil,
                              complete: @escaping @MainActor @Sendable (Result<JSON, RequestError>) -> Void) {
          #{web_csrf}
          Transport.calls.append(.init(url: url, method: method, parameters: parameters, headers: headers,
                                       noCookie: noCookie, cancellation: cancellation))
          Transport.pending.append { response in
              do {
                  complete(.success(try parseJSONResponse(response.get(), dataObj: "data", requestDescription: url)))
              } catch let error as RequestError { complete(.failure(error)) }
              catch { complete(.failure(.decodeFail(message: error.localizedDescription))) }
          }
      }
      #{web_parser}
  }
  @MainActor enum ApiRequest {
      static func requestJSON(_ url: String, method: HTTPMethod, parameters: Parameters, auth: Bool,
                              cancellation: RequestCancellation, session: Int,
                              complete: @escaping @MainActor @Sendable (Result<JSON, RequestError>) -> Void) {
          assert(!auth, "must not substitute the active account token")
          assert(session == NoCookieSession.session)
          Transport.calls.append(.init(url: url, method: method, parameters: parameters, headers: nil,
                                       noCookie: true, cancellation: cancellation))
          Transport.pending.append { response in
              do {
                  let json = JSON(try response.get())
                  #{api_code_guard}
                  guard errorCode == 0 else {
                      throw RequestError.statusFail(code: errorCode, message: json["message"].stringValue)
                  }
                  complete(.success(json))
              } catch let error as RequestError { complete(.failure(error)) }
              catch { complete(.failure(.decodeFail(message: error.localizedDescription))) }
          }
      }
  }
  #{requests}
  @main struct Check {
      @MainActor static func waitForRequest() async {
          while Transport.pending.isEmpty { await Task.yield() }
      }
      @MainActor static func main() async throws {
          let a = try VideoActionAccount.capture()
          assert(a.isCurrent)
          let writes: [(String, [String: String], @MainActor () async throws -> Void)] = [
              ("/toview/add", ["aid": "42"], { try await WebRequest.requestAddToView(aid: 42, account: a) }),
              ("/toview/del", ["aid": "42"], { try await WebRequest.requestRemoveToView(aid: 42, account: a) }),
              ("/toview/del", ["viewed": "true"], { try await WebRequest.requestClearViewedToView(account: a) }),
              ("/resource/deal", ["rid": "42", "type": "2", "add_media_ids": "99"],
                  { try await WebRequest.requestQuickFavorite(aid: 42, folderID: 99, account: a) }),
              ("/view/dislike", ["aid": "42", "dislike": "0", "access_key": "A"],
                  { try await WebRequest.requestQuickDislike(aid: 42, account: a) }),
          ]
          for (suffix, expected, write) in writes {
              for body in [#"{"code":0,"data":null}"#, #"{"code":0}"#, #"{"code":0,"data":{}}"#,
                           #"{"code":0,"data":1}"#] {
                  let task = Task { try await write() }
                  await waitForRequest()
                  let call = Transport.calls.last!
                  assert(call.url.hasSuffix(suffix) && call.method == .post && call.noCookie)
                  for (key, value) in expected {
                      assert(call.parameters[key].map { String(describing: $0) } == value)
                  }
                  if suffix != "/view/dislike" {
                      assert(call.headers?["Cookie"]?.contains("bili_jct=csrf") == true)
                      assert(call.parameters["csrf"] as? String == "csrf" && call.parameters["biliCSRF"] as? String == "csrf")
                  }
                  Transport.reply(body)
                  do { try await task.value } catch {
                      fatalError("valid write failed: \\(suffix) \\(body): \\(error)")
                  }
              }
              let rejected = Task { try await write() }
              await waitForRequest()
              Transport.reply(#"{"code":-101,"message":"expired","data":{}}"#)
              do { try await rejected.value; assertionFailure("server failure must throw") }
              catch RequestError.statusFail(let code, let message) { assert(code == -101 && message == "expired") }
              for malformed in ["<html>503</html>", "{}", #"{"code":"0"}"#] {
                  let invalid = Task { try await write() }
                  await waitForRequest(); Transport.reply(malformed)
                  do { try await invalid.value; assertionFailure("malformed envelope accepted") } catch RequestError.decodeFail {}
              }
              let failed = Task { try await write() }
              await waitForRequest(); Transport.fail()
              do { try await failed.value; assertionFailure("transport failure accepted") } catch RequestError.networkFail {}
          }
          let cancelled = Task { try await WebRequest.requestAddToView(aid: 42, account: a) }
          await waitForRequest()
          cancelled.cancel()
          assert(Transport.calls.last?.cancellation?.isCancelled == true)
          Transport.reply()
          do { try await cancelled.value; assertionFailure("cancelled write accepted") } catch is CancellationError {}
          let beforeRotation = Transport.calls.count
          CookieHandler.shared.csrfToken = "rotated"
          do { try await WebRequest.requestAddToView(aid: 42, account: a); assertionFailure("stale CSRF accepted") }
          catch is CancellationError {}
          assert(Transport.calls.count == beforeRotation)
          CookieHandler.shared.csrfToken = "csrf"
          let clear = Task { try await WebRequest.requestClearViewedToView(account: a) }
          await waitForRequest()
          assert(Transport.calls.last!.parameters["viewed"] as? String == "true")
          AccountManager.shared.switchTo(2)
          AccountManager.shared.switchTo(1)
          assert(!a.isCurrent, "A-B-A must invalidate an old action")
          Transport.reply()
          do { try await clear.value; assertionFailure("late old-account success accepted") } catch is CancellationError {}
          let count = Transport.calls.count
          do { try await WebRequest.requestAddToView(aid: 42, account: a); assertionFailure("stale menu dispatched") } catch is CancellationError {}
          assert(Transport.calls.count == count)
          let current = try VideoActionAccount.capture()
          let contains = Task { try await WebRequest.requestVideoToViewContains(aid: 42, account: current) }
          await waitForRequest()
          Transport.reply(#"{"code":0,"data":{"list":[{"aid":42}]}}"#)
          let isAdded = try await contains.value
          assert(isAdded, "menu membership comes from the server, not a global aid cache")
          let list = Task { try await WebRequest.requestToView(account: current) }
          await waitForRequest(); Transport.reply(#"{"code":0,"data":{"list":[{"aid":42}]}}"#)
          let items = try await list.value
          assert(items.map { $0.aid } == [42])
          let folders = Task { try await WebRequest.requestQuickFavoriteList(account: current) }
          await waitForRequest(); Transport.reply(#"{"code":0,"data":{"list":[{"id":99,"title":"Folder"}]}}"#)
          let favorites = try await folders.value
          assert(favorites.map { $0.id } == [99] && favorites.first?.title == "Folder")
          let invalidRead = Task { try await WebRequest.requestToView(account: current) }
          await waitForRequest(); Transport.reply()
          do { _ = try await invalidRead.value; assertionFailure("null typed read accepted") } catch RequestError.decodeFail {}
          let malformedRead = Task { try await WebRequest.requestQuickFavoriteList(account: current) }
          await waitForRequest(); Transport.reply(#"{"code":0,"data":{"list":[{"id":"wrong"}]}}"#)
          do { _ = try await malformedRead.value; assertionFailure("untyped folders accepted") } catch is DecodingError {}
          print("PASS: real SwiftyJSON null, missing and scalar data succeed for all five writes; business, envelope and transport failures still throw")
          print("PASS: typed reads, pinned CSRF/cookies/token, NoCookieSession, cancellation and A-B-A fencing")
      }
  }
SWIFT
Dir.mktmpdir('video-quick-actions-') do |dir|
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '5', '-emit-library', '-emit-module',
                                   '-module-name', 'SwiftyJSON', '-module-cache-path', "#{dir}/cache",
                                   '-o', "#{dir}/libSwiftyJSON.dylib", json_source)
  abort output unless status.success?
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache",
                                   '-I', dir, '-L', dir, '-lSwiftyJSON', '-Xlinker', '-rpath', '-Xlinker', dir,
                                   '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: video action behavior' unless status.success?
end
