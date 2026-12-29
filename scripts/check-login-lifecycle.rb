# ## [2026-12-30]
# - Test one registration and reject a web bootstrap completion after disappearance.
require 'open3'

source = File.read(File.expand_path('../BilibiliLive/LoginViewController.swift', __dir__))
names = %w[initValidation startValidationTimer stopValidationTimer didValidationSuccess loopValidation]
methods = names.map { |name| source[/    func #{name}\(\).*?\n    \}/m] || abort("Missing #{name}") }.join("\n")
disappear = source[/    override func viewWillDisappear.*?\n    \}/m] || abort('Missing disappearance cleanup')
swift = <<~SWIFT
  import Foundation
  @MainActor class Base { func viewWillDisappear(_ animated: Bool) {} }
  @MainActor final class ImageView { var image: String? }
  @MainActor enum ApiRequest {
      enum State { case expire, waiting, success(String, String), fail }
      static var qr = [(String, String) -> Void]()
      static var validation = [(State) -> Void]()
      static func requestLoginQR(_ callback: @escaping (String, String) -> Void) { qr.append(callback) }
      static func verifyLoginQR(code: String, _ callback: @escaping (State) -> Void) { validation.append(callback) }
  }
  @MainActor final class AccountManager {
      struct Account { let token: String }
      static let shared = AccountManager()
      static var currentToken: String?
      var registrations = 0
      func registerAccount(token: String, cookies: String, isCurrent: () -> Bool, _ callback: (Result<Account, NSError>) -> Void) {
          guard isCurrent() else { return }
          registrations += 1; Self.currentToken = token
          callback(.success(Account(token: token)))
      }
  }
  @MainActor enum WebRequest {
      static var pending: (() -> Void)?
      static func requestIndex(completion: @escaping () -> Void) { pending = completion }
  }
  @MainActor final class AppDelegate {
      static let shared = AppDelegate()
      var navigations = 0
      func showTabBar() { navigations += 1 }
  }
  @MainActor final class Probe: Base {
      var timer: Timer?
      var currentLevel = 0, finalLevel = 200
      var oauthKey = ""
      var validationGeneration = 0
      let loginState = ImageView()
      func generateQRCode(from text: String) -> String? { text }
      func showLoginFailure(_ error: Error) { assertionFailure("Unexpected storage failure") }
      #{methods}
      #{disappear}
  }
  struct Check {
      @MainActor static func main() {
          let probe = Probe()
          probe.initValidation()
          probe.initValidation()
          ApiRequest.qr[0]("old", "old image")
          assert(probe.timer == nil && probe.loginState.image == nil)
          ApiRequest.qr[1]("new", "new image")
          assert(probe.oauthKey == "new" && probe.timer != nil)
          let oldTimer = probe.timer!
          probe.startValidationTimer()
          assert(!oldTimer.isValid)
          probe.timer!.fire()
          assert(ApiRequest.validation.count == 1)
          probe.viewWillDisappear(false)
          ApiRequest.validation[0](.expire)
          ApiRequest.validation[0](.success("old", "cookies"))
          assert(probe.timer == nil && probe.loginState.image == nil)
          assert(ApiRequest.qr.count == 2 && AccountManager.shared.registrations == 0)
          probe.finalLevel = 0
          probe.startValidationTimer()
          probe.timer!.fire()
          assert(probe.timer == nil && ApiRequest.validation.count == 1)
          probe.finalLevel = 200
          probe.startValidationTimer()
          probe.timer!.fire()
          ApiRequest.validation[1](.success("new", "cookies"))
          ApiRequest.validation[1](.success("new", "cookies"))
          ApiRequest.validation[1](.expire)
          assert(AccountManager.shared.registrations == 1 && ApiRequest.qr.count == 2)
          assert(AppDelegate.shared.navigations == 0)
          probe.viewWillDisappear(false)
          WebRequest.pending?()
          assert(AppDelegate.shared.navigations == 0)
          print("PASS: actual login lifecycle rejects stale callbacks, replaces timers and stops at expiry")
      }
  }
  Check.main()
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: login lifecycle regression' unless status.success?
