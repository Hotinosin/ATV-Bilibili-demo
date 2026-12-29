require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
menu = File.read("#{root}/BilibiliLive/Component/Feed/VideoQuickActionMenu.swift")
abort 'FAIL: quick-menu static titles/messages must use localization keys' if menu.match?(/(?:title|message|failureTitle): "[^"\n]*\p{Han}/)
abort 'FAIL: localized error titles must not concatenate a Chinese suffix' if menu.include?('toViewTitle +')
menu = menu.sub('import UIKit', 'import Foundation').sub('private var task:', 'var task:')
base = File.read("#{root}/BilibiliLive/Component/Feed/StandardVideoCollectionViewController.swift")
registration = base[/        if self is MobileRecommendViewController.*?\n        }/m]
abort 'FAIL: scoped feed long-press registration missing' unless registration
flow = File.read("#{root}/BilibiliLive/Module/ViewController/FeedFlowBrowserViewController.swift")
flow_handler = flow[/        let contextActions: \(String\) -> \[FeedContextAction\] = (\{ \[weak self\] identity in.*?\n        })/m, 1]
abort 'FAIL: immersive long-press bridge missing' unless flow_handler
screen = File.read("#{root}/BilibiliLive/Module/ViewController/FeedFlowScreen.swift")
grid = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
abort 'FAIL: SwiftUI feeds must not install native Select recognition' if [grid, flow].any? { |source| source.include?('RemoteSelectLongPress') }
abort 'FAIL: row actions must use the actual item identity' unless
  grid.include?('.feedContextMenu { contextActions?(item.data) ?? [] }') &&
  screen.include?('.feedContextMenu { contextActions(item.identityKey) }') &&
  flow.include?('contextActions: contextActions,')
abort 'FAIL: collapsed preview must share system menu handling' unless screen.include?('.feedContextMenu { state.selectedIdentity.map(contextActions) ?? [] }')
abort 'FAIL: delayed personal-page menu registration must update SwiftUI' unless grid.include?('host?.rootView.contextActions = contextActions.map')
swift = <<~SWIFT
  import Foundation
  struct FeedContextAction {
      let title: String
      let perform: () -> Void
  }
  @MainActor class UIViewController {
      struct View { let window: Int? = 1 }
      var viewIfLoaded: View? = View()
      var isBeingDismissed = false
      var presentedViewController: UIViewController?
      var presentationCount = 0
      func present(_ controller: UIViewController, animated: Bool) { presentedViewController = controller; presentationCount += 1 }
      func dismiss(animated: Bool, completion: () -> Void) { presentedViewController = nil; completion() }
  }
  @MainActor final class UIAlertController: UIViewController {
      enum Style { case actionSheet, alert }
      let title: String?; let message: String?; var actions: [UIAlertAction] = []
      init(title: String?, message: String?, preferredStyle: Style) { self.title = title; self.message = message }
      func addAction(_ action: UIAlertAction) { actions.append(action) }
  }
  @MainActor struct UIAlertAction {
      enum Style { case `default`, destructive, cancel }
      let title: String; let handler: ((UIAlertAction) -> Void)?
      init(title: String, style: Style, handler: ((UIAlertAction) -> Void)? = nil) { self.title = title; self.handler = handler }
      func select() { handler?(self) }
  }
  @MainActor final class ActionSelectionState {
      let options: [String]
      init(title: String, options: [String]) { self.options = options }
  }
  @MainActor final class ActionSelectionViewController: UIViewController {
      let state: ActionSelectionState; let onSelect: (Int) -> Void
      init(state: ActionSelectionState, onSelect: @escaping (Int) -> Void) { self.state = state; self.onSelect = onSelect }
  }
  @MainActor struct VideoActionAccount {
      static var generation = 0
      let version: Int
      static func capture() throws -> Self { Self(version: generation) }
      var isCurrent: Bool { version == Self.generation }
      func requireCurrent() throws { try Task.checkCancellation(); if !isCurrent { throw CancellationError() } }
  }
  @MainActor final class ToViewObserver: NSObject {
      var versions: [Int] = []
      @objc func didChange(_ notification: Notification) {
          guard let account = notification.object as? VideoActionAccount, account.isCurrent else {
              fatalError("invalid watch-later notification scope")
          }
          versions.append(account.version)
      }
  }
  struct VideoActionFavorite: Sendable { let id: Int; let title: String }
  @MainActor enum WebRequest {
      enum Reply: Sendable { case added(Bool), folders([VideoActionFavorite]), success }
      static var calls: [String] = []
      static var reply: CheckedContinuation<Reply, Error>?
      static func send(_ name: String) async throws -> Reply {
          calls.append(name)
          return try await withCheckedThrowingContinuation { reply = $0 }
      }
      static func requestVideoToViewContains(aid: Int, account: VideoActionAccount) async throws -> Bool {
          guard case let .added(value) = try await send("status.\\(aid)") else { fatalError() }; return value
      }
      static func requestAddToView(aid: Int, account: VideoActionAccount) async throws { _ = try await send("add.\\(aid)") }
      static func requestRemoveToView(aid: Int, account: VideoActionAccount) async throws { _ = try await send("remove.\\(aid)") }
      static func requestQuickDislike(aid: Int, account: VideoActionAccount) async throws { _ = try await send("dislike.\\(aid)") }
      static func requestQuickFavorite(aid: Int, folderID: Int, account: VideoActionAccount) async throws { _ = try await send("favorite.\\(aid).\\(folderID)") }
      static func requestQuickFavoriteList(account: VideoActionAccount) async throws -> [VideoActionFavorite] {
          guard case let .folders(value) = try await send("folders") else { fatalError() }; return value
      }
  }
  #{menu}
  protocol DisplayData { var aid: Int { get }; var title: String { get } }
  struct Video: DisplayData { let aid: Int; let title = "Video"; var identityKey: String { String(aid) } }
  @MainActor class FeedProbe: UIViewController {
      typealias T = Video
      final class Collection { var contextActions: ((any DisplayData) -> [FeedContextAction])? }
      let collectionVC = Collection()
      let videoQuickActions = VideoQuickActionMenu()
      func setup() { #{registration} }
  }
  final class MobileRecommendViewController: FeedProbe {}
  final class WebRecommendViewController: FeedProbe {}
  final class HotViewController: FeedProbe {}
  final class RankingVideoContentViewController: FeedProbe {}
  @MainActor final class FlowProbe: UIViewController {
      let videoQuickActions = VideoQuickActionMenu()
      let items = [Video(aid: 42)]
      func actions(_ identity: String) -> [FeedContextAction] {
          let handler: (String) -> [FeedContextAction] = #{flow_handler}
          return handler(identity)
      }
  }
  @main struct Check {
      @MainActor static func waitForRequest() async { while WebRequest.reply == nil { await Task.yield() } }
      @MainActor static func respond(_ reply: WebRequest.Reply) {
          let continuation = WebRequest.reply!; WebRequest.reply = nil; continuation.resume(returning: reply)
      }
      @MainActor static func fail() {
          let continuation = WebRequest.reply!; WebRequest.reply = nil
          continuation.resume(throwing: NSError(domain: "server rejected", code: -1))
      }
      @MainActor static func open(_ menu: VideoQuickActionMenu, _ presenter: UIViewController) -> [FeedContextAction] {
          presenter.presentedViewController = nil
          return menu.actions(aid: 42, from: presenter)
      }
      @MainActor static func toggle(_ action: FeedContextAction, added: Bool) async {
          action.perform()
          await waitForRequest(); respond(.added(added))
      }
      @MainActor static func main() async {
          let menu = VideoQuickActionMenu(), presenter = UIViewController()
          let observer = ToViewObserver()
          NotificationCenter.default.addObserver(observer, selector: #selector(ToViewObserver.didChange(_:)),
              name: Notification.Name("VideoQuickActionToViewDidChange"), object: nil)
          assert(menu.actions(aid: 0, from: presenter).isEmpty)
          var sheet = open(menu, presenter)
          assert(WebRequest.calls.isEmpty)
          assert(sheet.map(\\.title) == ["切换稍后再看", "收藏视频", "不感兴趣"])
          sheet[0].perform()
          sheet[0].perform()
          await waitForRequest()
          assert(WebRequest.calls == ["status.42"] && presenter.presentedViewController == nil)
          respond(.added(false))
          await waitForRequest()
          assert(WebRequest.calls.last == "add.42" && presenter.presentationCount == 0,
                 "must not show success before server confirmation")
          fail(); await menu.task?.value
          assert((presenter.presentedViewController as! UIAlertController).title == "加入稍后再看失败")
          assert(observer.versions.isEmpty, "failed add must not invalidate")
          sheet = open(menu, presenter)
          await toggle(sheet[0], added: true)
          await waitForRequest(); respond(.success); await menu.task?.value
          assert(WebRequest.calls.last == "remove.42")
          assert((presenter.presentedViewController as! UIAlertController).title == "已移出稍后再看")
          assert(observer.versions == [0], "successful remove invalidates once")
          sheet = open(menu, presenter)
          await toggle(sheet[0], added: true)
          await waitForRequest(); fail(); await menu.task?.value
          assert(observer.versions == [0], "failed remove must not invalidate")
          sheet = open(menu, presenter)
          sheet[1].perform(); await waitForRequest()
          respond(.folders([.init(id: 10, title: "Same"), .init(id: 20, title: "Same")]))
          await menu.task?.value
          let picker = presenter.presentedViewController as! ActionSelectionViewController
          assert(picker.state.options == ["Same", "Same"])
          picker.onSelect(1); await waitForRequest()
          assert(WebRequest.calls.last == "favorite.42.20", "duplicate folder titles retain distinct IDs")
          fail(); await menu.task?.value
          assert((presenter.presentedViewController as! UIAlertController).title == "收藏失败")
          sheet = open(menu, presenter)
          sheet[1].perform(); await waitForRequest()
          respond(.folders([.init(id: 20, title: "Folder")])); await menu.task?.value
          (presenter.presentedViewController as! ActionSelectionViewController).onSelect(0)
          await waitForRequest(); respond(.success); await menu.task?.value
          assert(observer.versions == [0], "favorite success must not invalidate watch later")
          sheet = open(menu, presenter)
          sheet[2].perform(); await waitForRequest()
          respond(.success); await menu.task?.value
          assert(observer.versions == [0], "dislike success must not invalidate watch later")
          sheet = open(menu, presenter)
          await toggle(sheet[0], added: false)
          await waitForRequest()
          let presentations = presenter.presentationCount
          VideoActionAccount.generation += 2
          respond(.success); await menu.task?.value
          assert(presenter.presentationCount == presentations, "old account success must not present feedback")
          assert(observer.versions == [0], "old account success must not invalidate the current cache")
          let count = WebRequest.calls.count
          sheet[0].perform(); await Task.yield()
          assert(WebRequest.calls.count == count, "stale menu must not dispatch mutations")
          sheet = open(menu, presenter)
          sheet[0].perform()
          await waitForRequest()
          VideoActionAccount.generation += 1
          respond(.added(true)); await menu.task?.value
          assert(presenter.presentedViewController == nil && WebRequest.calls.last == "status.42",
                 "late status must not dispatch a mutation for the old account")
          sheet = open(menu, presenter)
          sheet[1].perform(); await waitForRequest(); respond(.folders([])); await menu.task?.value
          assert((presenter.presentedViewController as! UIAlertController).title == "暂无收藏夹")
          for adapter in [MobileRecommendViewController(), WebRecommendViewController(), HotViewController(), RankingVideoContentViewController()] as [FeedProbe] {
              adapter.setup()
              let menuItems = adapter.collectionVC.contextActions?(Video(aid: 42))
              assert(menuItems?.map(\\.title) == ["切换稍后再看", "收藏视频", "不感兴趣"])
          }
          let personal = FeedProbe()
          var originalDeletes = 0
          personal.collectionVC.contextActions = { _ in [.init(title: "Delete") { originalDeletes += 1 }] }
          personal.setup()
          personal.collectionVC.contextActions?(Video(aid: 42)).first?.perform()
          assert(originalDeletes == 1, "non-feed lists retain their own long-press behavior")
          let flow = FlowProbe()
          let before = WebRequest.calls.count
          assert(flow.actions("missing").isEmpty, "stale immersive identity cannot open a menu")
          assert(flow.actions("42").count == 3)
          assert(WebRequest.calls.count == before, "opening menus never performs network operations")
          let offscreen = UIViewController()
          sheet = open(menu, offscreen)
          await toggle(sheet[0], added: false)
          await waitForRequest()
          let visibleCount = offscreen.presentationCount
          offscreen.viewIfLoaded = nil
          respond(.success); await menu.task?.value
          assert(offscreen.presentationCount == visibleCount, "offscreen completion cannot present feedback")
          assert(observer.versions == [0, 3], "successful add invalidates even after the presenter leaves")
          weak var weakMenu: VideoQuickActionMenu?
          weak var weakPresenter: UIViewController?
          var pending: Task<Void, Never>?
          do {
              let temporary = VideoQuickActionMenu(), owner = UIViewController()
              weakMenu = temporary; weakPresenter = owner
              temporary.actions(aid: 42, from: owner)[0].perform()
              pending = temporary.task
              await waitForRequest()
          }
          assert(weakMenu == nil && weakPresenter == nil, "long-press task must not retain its menu or page")
          respond(.added(false)); await pending?.value
          print("PASS: production quick menu duplicate suppression, server-driven toggle, deferred success, visible failures, favorite folder identity and stale UI rejection")
          print("PASS: production recommendation/hot/ranking registration, personal-action preservation and immersive identity bridge")
          print("PASS: pending long-press work releases its menu/page; offscreen completion cannot present feedback")
          print("PASS: only current-account add/remove success invalidates watch later")
      }
  }
SWIFT
Dir.mktmpdir('video-quick-menu-') do |dir|
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: quick menu behavior' unless status.success?
end
