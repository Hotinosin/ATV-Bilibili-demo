require 'open3'

root = File.expand_path('..', __dir__)
account = File.read("#{root}/BilibiliLive/AccountManager.swift").sub('import SwiftyJSON', '').sub('UserDefaults.standard', 'testDefaults')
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
  enum RequestError: Error { case networkFail }
  struct JSON {
      let values: [String: String]
      let key: String
      subscript(_ key: String) -> JSON { JSON(values: values, key: key) }
      var stringValue: String { values[key] ?? "" }
      var intValue: Int { Int(stringValue) ?? 0 }
  }
  @MainActor enum WebRequest {
      static func requestLoginInfo(accessKey: String?, complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)?) {
          complete?(.success(JSON(values: ["mid": accessKey ?? "0", "uname": "Test", "face": ""], key: "")))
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
      manager.registerAccount(token: token, cookies: []) { account in assert(account.profile.mid == mid) }
      assert(AccountManager.currentToken == token)
  }
  assert(manager.accounts.count == 2 && manager.activeAccount?.profile.mid == 2)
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
  _ = manager.removeAccount(manager.activeAccount!)
  assert(AccountManager.currentToken?.mid == 2)
  manager.removeAllAccounts()
  assert(AccountManager.currentToken == nil && !manager.isLoggedIn)
  print("PASS: actual Swift 6 account manager, register/switch/remove, persistence and concurrent token snapshots")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: account isolation regression' unless status.success?
