require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/Personal/ToViewViewController.swift")
abort 'FAIL: ToView static alert titles/messages must use localization keys' if source.match?(/(?:title|message|failureTitle): "[^"\n]*\p{Han}/)
methods = source[/    private func confirmClearWatched\(\).*?(?=    override func request\()/m]
abort 'FAIL: guarded ToView clear/delete workflow missing' unless methods
controller = source[/^class ToViewViewController: .*?^\}/m]
abort 'FAIL: missing production ToView controller' unless controller
controller = controller.gsub(/^    (?:override |private )func (?:setupCollectionView|updateActionHeader|goDetail)\(.*?^    \}\n/m, '')
                       .sub('private var mutationTask', 'var mutationTask')
base = File.read("#{root}/BilibiliLive/Component/Feed/StandardVideoCollectionViewController.swift")
base_refresh = base[/    func reloadData\(\) \{.*?(?=    \/\/ MARK: - Private)/m]
base_age = base[/    func autoReloadIfNeed\(\) \{.*?(?=    @objc private func didBecomeActive)/m]
base_foreground = base[/    @objc private func didBecomeActive\(\) \{.*?^    \}/m]&.sub('@objc private ', '@objc ')
base_disappear = base[/    override func viewDidDisappear.*?^    \}/m]&.sub('override ', '')&.sub("        super.viewDidDisappear(animated)\n", '')
abort 'FAIL: missing production feed refresh workflow' unless base_refresh && base_age && base_foreground && base_disappear &&
  base.include?('selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification')
swift = <<~SWIFT
  import Foundation
  @MainActor enum AccountManager {
      static let didUpdateNotification = Notification.Name("account.changed")
      static func switchAccount() {
          VideoActionAccount.generation += 1
          NotificationCenter.default.post(name: didUpdateNotification, object: nil)
      }
  }
  @MainActor enum VideoQuickActionMenu {
      static let toViewDidChange = Notification.Name("VideoQuickActionToViewDidChange")
  }
  @MainActor struct VideoActionAccount {
      static var generation = 0
      static var sessionGeneration: Int { generation }
      let version: Int
      static func capture() throws -> Self { Self(version: generation) }
      var isCurrent: Bool { version == Self.generation }
      func requireCurrent() throws { try Task.checkCancellation(); if !isCurrent { throw CancellationError() } }
  }
  struct ToViewData { let aid: Int }
  @MainActor struct UIAlertAction {
      enum Style { case destructive, cancel }
      let title: String; let style: Style; let handler: ((UIAlertAction) -> Void)?
      init(title: String, style: Style, handler: ((UIAlertAction) -> Void)? = nil) {
          self.title = title; self.style = style; self.handler = handler
      }
      func select() { handler?(self) }
  }
  @MainActor final class UIAlertController {
      enum Style { case alert }
      let title: String?; let message: String?; var actions: [UIAlertAction] = []
      init(title: String?, message: String?, preferredStyle: Style) { self.title = title; self.message = message }
      func addAction(_ action: UIAlertAction) { actions.append(action) }
  }
  @MainActor enum WebRequest {
      static var calls: [String] = []
      static var reply: CheckedContinuation<Void, Error>?
      static var readVersions: [Int] = []
      static var reads: [CheckedContinuation<[ToViewData], Error>] = []
      static func requestToView(account: VideoActionAccount) async throws -> [ToViewData] {
          readVersions.append(account.version)
          let data: [ToViewData] = try await withCheckedThrowingContinuation { reads.append($0) }
          try account.requireCurrent()
          return data
      }
      static func requestClearViewedToView(account: VideoActionAccount) async throws {
          calls.append("clear"); try await withCheckedThrowingContinuation { reply = $0 }
      }
      static func requestRemoveToView(aid: Int, account: VideoActionAccount) async throws {
          calls.append("delete.\\(aid)"); try await withCheckedThrowingContinuation { reply = $0 }
      }
  }
  @MainActor final class Feed<T> {
      var displayDatas: [T] = []
      func finishLoading() {}
      func appendData(displayData: [T], replacing: Bool) { displayDatas = displayData }
  }
  @MainActor class UIViewController: NSObject {}
  @MainActor class StandardVideoCollectionViewController<T>: UIViewController {
      let collectionVC = Feed<T>()
      var lastReloadDate = Date(), reloadInterval: TimeInterval = 3600
      var reloading = false, reloadRequested = false, reloadVersion = 0, page = 0
      var refreshTask: Task<Void, Never>?, paginationTask: Task<Void, Never>?
      var isViewLoaded = false
      var isBeingDismissed = false, isMovingFromParent = false
      struct Navigation { var isBeingDismissed = false }
      var navigationController: Navigation?
      struct View { var window: Int? }; var view = View(window: nil)
      var viewIfLoaded: View? { isViewLoaded ? view : nil }
      var presentedViewController: UIAlertController?
      var alerts = 0
      func clearPrefetch() {}
      func updateActionHeader() {}
      func supportPullToLoad() -> Bool { true }
      func request(page: Int) async throws -> [T] { fatalError() }
      func viewDidLoad() { isViewLoaded = true; reloadData() }
      func viewDidAppear(_ animated: Bool) { autoReloadIfNeed() }
      func didMove(toParent parent: UIViewController?) {}
      func present(_ alert: UIAlertController, animated: Bool) { alerts += 1; presentedViewController = alert }
      func dismiss(animated: Bool, completion: () -> Void) { presentedViewController = nil; completion() }
      #{base_disappear}
      #{base_refresh}
      #{base_age}
      #{base_foreground}
  }
  #{controller}
  @MainActor final class Probe {
      var mutationTask: Task<Void, Never>?
      var isMutating = false
      var alerts: [UIAlertController] = []
      var presentedViewController: UIAlertController?
      weak var confirmationAlert: UIAlertController?
      var reloads = 0
      struct View { let window: Int? = 1 }; var viewIfLoaded: View? = View()
      func updateActionHeader() {}
      func reloadData() { reloads += 1 }
      func present(_ alert: UIAlertController, animated: Bool) { alerts.append(alert); presentedViewController = alert }
      func dismiss(animated: Bool, completion: () -> Void) { presentedViewController = nil; completion() }
      #{methods.gsub('private func', 'func')}
  }
  @main struct Check {
      @MainActor static func waitForRequest() async { while WebRequest.reply == nil { await Task.yield() } }
      @MainActor static func respond(_ error: Error? = nil) {
          let reply = WebRequest.reply!; WebRequest.reply = nil
          if let error { reply.resume(throwing: error) } else { reply.resume() }
      }
      @MainActor static func read(_ aid: Int) async {
          while WebRequest.reads.isEmpty { await Task.yield() }
          WebRequest.reads.removeFirst().resume(returning: [ToViewData(aid: aid)])
      }
      @MainActor static func settle(_ page: ToViewViewController) async {
          while let task = page.refreshTask { await task.value }
      }
      @MainActor static func notifyQuickSuccess(_ account: VideoActionAccount) {
          NotificationCenter.default.post(name: VideoQuickActionMenu.toViewDidChange, object: account)
      }
      @MainActor static func checkCache() async throws {
          let page = ToViewViewController()
          let a = try VideoActionAccount.capture()
          notifyQuickSuccess(a)
          assert(!page.isViewLoaded && WebRequest.readVersions.isEmpty, "quick success cannot load an unused controller")
          page.view.window = 1
          page.viewDidLoad(); page.viewDidAppear(false)
          await read(1); await settle(page)
          assert(WebRequest.readVersions.count == 1 && page.collectionVC.displayDatas.first?.aid == 1)

          notifyQuickSuccess(a)
          assert(page.refreshTask != nil, "visible cache must schedule refresh immediately")
          page.viewDidAppear(false)
          await read(2); await settle(page)
          assert(WebRequest.readVersions.count == 2 && page.collectionVC.displayDatas.first?.aid == 2,
                 "visible invalidation refreshes once, including an immediate appearance")

          page.reloadData()
          while WebRequest.reads.isEmpty { await Task.yield() }
          notifyQuickSuccess(a)
          await read(3)
          while WebRequest.reads.isEmpty { await Task.yield() }
          assert(page.collectionVC.displayDatas.first?.aid == 2, "pre-write response cannot publish")
          await read(4); await settle(page)
          assert(WebRequest.readVersions.count == 4 && page.collectionVC.displayDatas.first?.aid == 4)

          page.reloadData()
          while WebRequest.reads.isEmpty { await Task.yield() }
          page.view.window = nil
          notifyQuickSuccess(a); notifyQuickSuccess(a)
          await read(5); await settle(page)
          assert(WebRequest.readVersions.count == 5 && page.collectionVC.displayDatas.first?.aid == 4,
                 "hidden invalidations must neither publish an older read nor start a new one")
          page.view.window = 1
          page.didMove(toParent: UIViewController())
          assert(page.refreshTask != nil, "direct tab reattachment must not rely solely on appearance forwarding")
          page.viewDidAppear(false)
          await read(6); await settle(page)
          page.viewDidAppear(false)
          assert(WebRequest.readVersions.count == 6 && page.collectionVC.displayDatas.first?.aid == 6)

          notifyQuickSuccess(a)
          page.isMovingFromParent = true; page.view.window = nil; page.viewDidDisappear(false)
          await settle(page)
          assert(WebRequest.readVersions.count == 6, "cancelled queued read must not start offscreen")
          page.isMovingFromParent = false; page.view.window = 1; page.viewDidAppear(false)
          await read(7); await settle(page)
          assert(WebRequest.readVersions.count == 7 && page.collectionVC.displayDatas.first?.aid == 7)

          page.reloadData()
          while WebRequest.reads.isEmpty { await Task.yield() }
          page.view.window = nil
          notifyQuickSuccess(a)
          AccountManager.switchAccount(); AccountManager.switchAccount()
          assert(page.collectionVC.displayDatas.isEmpty, "account change must clear old visible records")
          notifyQuickSuccess(a)
          await read(8); await settle(page)
          assert(WebRequest.readVersions.count == 8, "old-account notification/read cannot refresh while hidden")
          page.view.window = 1; page.viewDidAppear(false)
          await read(9); await settle(page)
          assert(WebRequest.readVersions.count == 9 && WebRequest.readVersions.last == a.version + 2)
          notifyQuickSuccess(a)
          assert(page.refreshTask == nil && page.collectionVC.displayDatas.first?.aid == 9,
                 "A-B-A must reject stale success after the new cache is loaded")
          AccountManager.switchAccount()
          assert(page.collectionVC.displayDatas.isEmpty && page.refreshTask != nil)
          await read(10); await settle(page)
          assert(WebRequest.readVersions.last == a.version + 3 && page.collectionVC.displayDatas.first?.aid == 10)

          let current = try VideoActionAccount.capture()
          notifyQuickSuccess(current)
          while WebRequest.reads.isEmpty { await Task.yield() }
          WebRequest.reads.removeFirst().resume(throwing: NSError(domain: "read timed out", code: -1001))
          await settle(page)
          assert(WebRequest.readVersions.count == 11 && page.refreshTask == nil && page.alerts == 1,
                 "a failed invalidation refresh must not start an automatic retry")
          assert(page.collectionVC.displayDatas.first?.aid == 10, "failed refresh retains the current account's last records")
          page.lastReloadDate = .distantPast
          page.didBecomeActive()
          assert(page.refreshTask == nil && WebRequest.readVersions.count == 11,
                 "foreground alone must not retry a failed invalidation, even when the cache is old")
          page.presentedViewController = nil
          page.view.window = nil; page.viewDidDisappear(false)
          page.view.window = 1; page.viewDidAppear(false)
          assert(page.refreshTask != nil, "a failed read must leave the cache dirty for reentry")
          page.viewDidAppear(false)
          await read(12); await settle(page)
          page.viewDidAppear(false)
          assert(WebRequest.readVersions.count == 12 && page.collectionVC.displayDatas.first?.aid == 12,
                 "successful reentry consumes the invalidation without duplicate reads")

          page.lastReloadDate = .distantPast
          page.didBecomeActive()
          assert(page.refreshTask != nil, "normal age-based foreground refresh must still work")
          await read(13); await settle(page)

          notifyQuickSuccess(current)
          while WebRequest.reads.isEmpty { await Task.yield() }
          WebRequest.reads.removeFirst().resume(throwing: NSError(domain: "read timed out", code: -1001))
          await settle(page)
          page.didBecomeActive()
          assert(page.refreshTask == nil && WebRequest.readVersions.count == 14)
          page.reloadData()
          await read(15); await settle(page)
          assert(WebRequest.readVersions.count == 15 && page.collectionVC.displayDatas.first?.aid == 15,
                 "manual refresh retries a failed invalidation without leaving the page")
          print("PASS: loaded ToView cache refreshes once when visible or on reentry; superseded reads and A-B-A are fenced")
          print("PASS: a failed invalidation read makes zero foreground retries and exactly one on reentry")
      }
      @MainActor static func main() async throws {
          let p = Probe()
          p.confirmClearWatched()
          assert(WebRequest.calls.isEmpty && p.alerts.last!.message!.contains("无法撤销"))
          p.alerts.last!.actions.last!.select()
          assert(WebRequest.calls.isEmpty && p.reloads == 0, "cancel must not delete")
          p.confirmClearWatched()
          let confirmation = p.alerts.last!.actions.first!
          confirmation.select(); confirmation.select()
          await waitForRequest()
          assert(WebRequest.calls == ["clear"] && p.reloads == 0 && p.isMutating)
          respond(NSError(domain: "rejected", code: 1))
          await p.mutationTask?.value
          assert(p.reloads == 0 && !p.isMutating && p.alerts.last!.title == "清除失败")
          p.confirmClearWatched(); p.alerts.last!.actions.first!.select()
          await waitForRequest(); respond(); await p.mutationTask?.value
          assert(p.reloads == 1 && !p.isMutating, "refresh only after server success")
          p.confirmClearWatched()
          let old = p.alerts.last!.actions.first!
          VideoActionAccount.generation += 1
          let count = WebRequest.calls.count
          old.select()
          assert(WebRequest.calls.count == count, "old-account confirmation cannot dispatch")
          p.confirmClearWatched(); p.alerts.last!.actions.first!.select()
          await waitForRequest()
          VideoActionAccount.generation += 1
          let alerts = p.alerts.count
          respond(); await p.mutationTask?.value
          assert(p.reloads == 1 && p.alerts.count == alerts, "late success cannot refresh new account")
          p.confirmDelete(ToViewData(aid: 42))
          p.alerts.last!.actions.first!.select()
          await waitForRequest()
          assert(WebRequest.calls.last == "delete.42" && p.reloads == 1)
          respond(NSError(domain: "rejected", code: 2)); await p.mutationTask?.value
          assert(p.reloads == 1 && p.alerts.last!.title == "删除失败")
          print("PASS: production ToView irreversible confirmation, cancel, duplicate suppression, failure retention, success-only refresh and stale-account rejection")
          try await checkCache()
      }
  }
SWIFT
Dir.mktmpdir('to-view-actions-') do |dir|
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: ToView behavior' unless status.success?
end
