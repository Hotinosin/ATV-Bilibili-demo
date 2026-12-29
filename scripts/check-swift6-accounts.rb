# ## [2026-12-30]
# - Verify web cookies survive renewal and do not cross accounts.
require 'open3'

root = File.expand_path('..', __dir__)
account = File.read("#{root}/BilibiliLive/AccountManager.swift").split('private enum AccountCredentialStorage').first
  .sub('import SwiftyJSON', '').sub('import Security', '').sub('UserDefaults.standard', 'testDefaults').sub('private init()', 'init()')
token = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")[/struct LoginToken:.*?\n}/m]
login = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")[/    struct LoginResp:.*?\n    }/m]
cookie = File.read("#{root}/BilibiliLive/Request/CookieManager.swift")[/struct StoredCookie:.*?\n}/m]
abort 'FAIL: account value models missing' unless token && cookie
swift = <<~SWIFT
  import Foundation
  let suite = "atv.swift6.accounts.\\(UUID().uuidString)"
  let testDefaults = UserDefaults(suiteName: suite)!
  defer { testDefaults.removePersistentDomain(forName: suite) }
  #{token}
  enum ApiRequest { #{login} }
  #{cookie}
  enum RequestError: Error { case networkFail, decodeFail(message: String) }
  @MainActor enum AccountCredentialStorage {
      static var data: Data?
      static var fail = false
      static func read() throws -> Data? {
          if fail { throw RequestError.networkFail }
          return data
      }
      static func write(_ value: Data) throws {
          if fail { throw RequestError.networkFail }
          data = value
      }
  }
  struct JSON {
      let values: [String: String]
      let key: String
      subscript(_ key: String) -> JSON { JSON(values: values, key: key) }
      var stringValue: String { values[key] ?? "" }
      var intValue: Int { Int(stringValue) ?? 0 }
  }
  @MainActor enum WebRequest {
      static var deferProfile = false
      static var pending: (@MainActor @Sendable () -> Void)?
      static func requestLoginInfo(accessKey: String?, cookies: [StoredCookie], complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)?) {
          let result = JSON(values: ["mid": accessKey ?? "0", "uname": "Test", "face": ""], key: "")
          if deferProfile { pending = { complete?(.success(result)) } }
          else { complete?(.success(result)) }
      }
  }
  @MainActor final class CookieHandler {
      static let shared = CookieHandler()
      var cookies: [StoredCookie] = []
      func replaceCookies(with cookies: [StoredCookie]) { self.cookies = cookies }
      func currentStoredCookies() -> [StoredCookie] { cookies }
      func removeCookie() { cookies = [] }
  }
  #{account}
  func requireSendable<T: Sendable>(_ type: T.Type) {}
  requireSendable(ApiRequest.LoginResp.self)
  let decoder = JSONDecoder()
  decoder.keyDecodingStrategy = .convertFromSnakeCase
  let loginJSON = Data(#"{"token_info":{"mid":1,"access_token":"1","refresh_token":"refresh","expires_in":100},"cookie_info":{"domains":[],"cookies":[]}}"#.utf8)
  let response = try decoder.decode(ApiRequest.LoginResp.self, from: loginJSON)
  assert(response.tokenInfo.mid == 1 && response.cookieInfo.toCookies().isEmpty)
  let manager = AccountManager.shared
  manager.bootstrap()
  assert(AccountManager.currentToken == nil)
  for mid in [1, 2] {
      let token = LoginToken(mid: mid, accessToken: String(mid), refreshToken: "refresh", expiresIn: 100)
      manager.registerAccount(token: token, cookies: []) { result in assert((try? result.get())?.profile.mid == mid) }
      assert(AccountManager.currentToken == token)
  }
  assert(manager.accounts.count == 2 && manager.activeAccount?.profile.mid == 2)
  WebRequest.deferProfile = true
  var registrationCurrent = true
  let late = LoginToken(mid: 3, accessToken: "3", refreshToken: "late", expiresIn: 100)
  manager.registerAccount(token: late, cookies: [], isCurrent: { registrationCurrent }) { _ in
      assertionFailure("cancelled registration completed")
  }
  registrationCurrent = false
  WebRequest.pending?()
  assert(manager.accounts.count == 2 && manager.activeAccount?.profile.mid == 2)
  WebRequest.deferProfile = false
  let original = manager.accounts.first { $0.profile.mid == 1 }!.token
  func fixtureCookie(_ name: String, _ value: String) -> HTTPCookie {
      HTTPCookie(properties: [.name: name, .value: value, .domain: ".bilibili.com", .path: "/"])!
  }
  let webCookie = StoredCookie(cookie: fixtureCookie("buvid3", "account1"))
  manager.saveIndexCookies([webCookie], for: original)
  assert(manager.activeAccount?.cookies.isEmpty == true)
  manager.setActiveAccount(mid: 1)
  manager.saveIndexCookies([webCookie], for: original)
  manager.setActiveAccount(mid: 2)
  let refreshed = LoginToken(mid: 1, accessToken: "refreshed", refreshToken: "next", expiresIn: 100)
  manager.updateAccount(token: refreshed, replacing: original, cookies: [fixtureCookie("SESSDATA", "new")])
  assert(manager.activeAccount?.token.mid == 2 && AccountManager.currentToken?.mid == 2)
  assert(manager.activeAccount?.cookies.isEmpty == true)
  let renewedCookies = manager.accounts.first(where: { $0.profile.mid == 1 })!.cookies
  assert(Set(renewedCookies.map { $0.name }) == ["buvid3", "SESSDATA"])
  manager.handleAuthenticationFailure(for: original)
  assert(manager.accounts.count == 2, "obsolete token must not remove refreshed account")
  manager.updateAccount(token: original, replacing: original)
  assert(manager.accounts.first { $0.profile.mid == 1 }!.token == refreshed)
  manager.updateAccount(token: original, replacing: refreshed)
  let reader = Task.detached {
      for _ in 0..<10000 {
          let token = AccountManager.currentToken!
          assert(token.accessToken == String(token.mid))
      }
  }
  for index in 0..<1000 { manager.setActiveAccount(mid: index % 2 + 1) }
  await reader.value
  manager.setActiveAccount(mid: 1)
  manager.updateActiveProfile(username: "Changed", avatar: "avatar")
  assert(manager.activeAccount?.profile.username == "Changed")
  assert(testDefaults.data(forKey: "app.multiple.accounts") != nil)
  _ = try manager.removeAccount(manager.activeAccount!)
  assert(AccountManager.currentToken?.mid == 2)
  try manager.removeAllAccounts()
  assert(AccountManager.currentToken == nil && !manager.isLoggedIn)
  let legacyAccount = AccountManager.Account(token: original,
      profile: .init(mid: 1, username: "Legacy", avatar: ""), cookies: [], lastActiveAt: Date())
  let legacy = try JSONEncoder().encode([legacyAccount])
  AccountCredentialStorage.data = nil
  testDefaults.set(legacy, forKey: "app.multiple.accounts")
  testDefaults.set(1, forKey: "app.multiple.accounts.active")
  let migrated = AccountManager()
  assert(migrated.activeAccount?.token == original)
  let metadata = testDefaults.data(forKey: "app.multiple.accounts")!
  assert(!String(decoding: metadata, as: UTF8.self).contains("accessToken"))
  let secured = try JSONDecoder().decode([AccountManager.Account].self, from: AccountCredentialStorage.data!)
  assert(secured == [legacyAccount])
  assert(AccountManager().activeAccount?.token == original)
  AccountCredentialStorage.data = nil
  AccountCredentialStorage.fail = true
  testDefaults.set(legacy, forKey: "app.multiple.accounts")
  let unavailable = AccountManager()
  unavailable.bootstrap()
  assert(testDefaults.data(forKey: "app.multiple.accounts") == legacy)
  assert(testDefaults.integer(forKey: "app.multiple.accounts.active") == 1)
  unavailable.registerAccount(token: original, cookies: []) { result in
      assert((try? result.get()) == nil, "unavailable storage must not report login success")
  }
  AccountCredentialStorage.fail = false
  unavailable.registerAccount(token: original, cookies: []) { result in
      assert((try? result.get())?.token == original, "storage must recover without restarting")
  }
  let durable = AccountCredentialStorage.data
  AccountCredentialStorage.fail = true
  do { _ = try unavailable.removeAccount(unavailable.activeAccount!); assertionFailure("logout silently succeeded") }
  catch {}
  assert(unavailable.activeAccount?.token == original && AccountCredentialStorage.data == durable)
  unavailable.updateAccount(token: refreshed, replacing: original)
  assert(unavailable.activeAccount?.token == original, "failed refresh write must roll back")
  unavailable.registerAccount(token: refreshed, cookies: []) { result in assert((try? result.get()) == nil) }
  assert(unavailable.activeAccount?.token == original)
  AccountCredentialStorage.fail = false
  _ = try unavailable.removeAccount(unavailable.activeAccount!)
  assert(AccountManager().accounts.isEmpty, "successful retry must persist logout")
  print("PASS: actual Swift 6 account manager, register/switch/remove, persistence and concurrent token snapshots")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: account isolation regression' unless status.success?
