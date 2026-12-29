require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
rail = File.read("#{root}/BilibiliLive/Component/Feed/FocusToMenuView.swift")
tabs = File.read("#{root}/BilibiliLive/Component/SegmentViewController.swift")
picker = File.read("#{root}/BilibiliLive/Component/SegmentTabsView.swift")
abort 'FAIL: all directions and focus entry must reach the hover cache' unless picker.include?('.onMoveCommand(perform: onMove)') && picker.include?('onFocusChanged(focused)') && tabs.include?('self?.handlePickerMove(direction)')
abort 'FAIL: picker must remain the SDK segmented picker' unless picker.include?('.pickerStyle(.segmented)')
focus_method = tabs[/    override func shouldUpdateFocus\(.*?(?=    func focusTopTabs)/m]
finder = tabs[/    private func nativePicker\(.*?(?=    override func shouldUpdateFocus)/m]
handoff = tabs[/    private func focusImmersiveContent\(\).*?(?=    override func viewDidLoad)/m]
empty_submissions = tabs[/    private var emptySubmissions: FollowsViewController\? \{.*?\n    }/m]
submission_source = File.read("#{root}/BilibiliLive/Module/ViewController/FollowsViewController.swift")
continue_action = submission_source[/    var hasEmptyContinueAction: Bool \{.*?\n    }/m]
abort 'FAIL: production focus method/finder missing' unless focus_method && finder && handoff
abort 'FAIL: populated feed must support downward tab handoff' unless tabs.include?('private var currentFeed: FeedCollectionViewController?') && tabs.include?('feed.focusCurrentItem()') && focus_method.include?('currentFeed?.displayDatas.isEmpty == false')
abort 'FAIL: selected index cannot substitute for hover focus' if (focus_method + finder).include?('tabsState.selected') || (focus_method + finder).include?('selectedSegmentIndex')
abort 'FAIL: boundary must compare actual hover with its preceding sample' unless finder.include?('view.isFocused, let title = view.accessibilityLabel') && finder.include?('previous == current') && finder.include?('current == picker.titleForSegment(at: 0)')
abort 'FAIL: obsolete context marker or diagnostics remain' if tabs.match?(/pickerHandledLeftMove|NSLog|print\(/)
abort 'FAIL: return paths must resample real focus' unless tabs.scan('handlePickerFocusChanged(true)').length == 2 && finder.include?('self.hoverSyncGeneration == generation')
abort 'FAIL: geometry/private state/diagnostics must not decide segment hover' if finder.match?(/firstFrame|focusFrame|convert\(|NSLog|print\(|isHighlighted|focused !== picker/)
drawer = File.read("#{root}/BilibiliLive/Component/CategoryViewController.swift")
abort 'FAIL: fallback focus must not reopen sidebar' unless rail.include?('if isFocused, context.focusHeading.contains(.left)')
abort 'FAIL: initial tabs must wait for appearance' unless tabs.match?(/override func viewDidAppear.*?requestedInitialFocus.*?focusTopTabs\(\)/m)
abort 'FAIL: nested tabs must not steal initial focus' unless tabs.include?('!(parent is SegmentViewController)')
abort 'FAIL: a left guide must not route sidebar entry back to its own tabs' if tabs.include?('leftFocusGuide.preferredFocusEnvironments = [segmentedControl]')
abort 'FAIL: tab handoff must target the SDK picker instead of a generic hosting root' unless tabs.include?('system.requestFocusUpdate(to: nativePicker(in: segmentedControl) ?? segmentedControl)')
abort 'FAIL: drawer return must preserve existing focus' unless drawer.include?('guard drawerHost != nil, !requestedInitialFocus')
abort 'FAIL: drawer must allow explicit programmatic focus transfer' unless drawer.include?('context.focusHeading != []')
grid = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
abort 'FAIL: normal directional focus must not force row scroll jumps' if grid.include?('let rowStart = index - index % style.feedColCount')
state = File.read("#{root}/BilibiliLive/Component/Feed/FeedGridState.swift")
abort 'FAIL: content focus must restore a retained identity before falling back to first item' unless grid.include?('let target = state.focusTarget') && state.include?('lastFocusedKey.flatMap') && state.include?('uiKey(for: $0) == key') && state.include?('?? items.first')
abort 'FAIL: non-banner thumbnails must share favorites top clearance' unless grid.include?('state.hasBanner ? state.contentInset.top : max(96, state.contentInset.top)')
abort 'FAIL: grids must share symmetric horizontal clearance without per-page compensation' unless grid.include?('max(60, state.contentInset.left)') && grid.include?('max(60, state.contentInset.right)') && !grid.include?('compactSidebarHeader') && !grid.include?('reservesSidebarSpace')
favorites = File.read("#{root}/BilibiliLive/Module/ViewController/FavoriteViewController.swift")
abort 'FAIL: favorites must separate folders and followed collections in shared top tabs' unless
  favorites.include?('class FavoriteViewController: SegmentViewController') &&
  favorites.include?('FavoriteFoldersViewController(collections: false)') &&
  favorites.include?('FavoriteFoldersViewController(collections: true)')
abort 'FAIL: compact favorites must not retain the old oversized top inset' unless
  !favorites.include?('top: 160')
abort 'FAIL: thumbnails must retain bottom focus clearance' unless grid.include?('max(60, state.contentInset.bottom)')
abort 'FAIL: feed backdrop must retain bounded thumbnail decoding and SwiftUI material' unless grid.include?('downsampleSize: CGSize(width: 640, height: 360)') && grid.include?('.overlay { Rectangle().fill(.thickMaterial) }') && !grid.include?('struct FeedGridBackground: UIViewRepresentable')
puts 'PASS: directional sidebar rail and one-time initial focus source contracts'

# Execute the actual production focus method with a small view-tree fixture.
# UIKit candidate selection itself still requires the native acceptance gate.
swift = <<~SWIFT
  import Foundation
  import CoreGraphics
  enum MoveCommandDirection { case left, right, up, down }
  let EVENT_COLLECTION_TO_SHOW_MENU = Notification.Name("fixture.showMenu")
  struct UIFocusHeading: OptionSet, Sendable {
      let rawValue: Int
      static let left = Self(rawValue: 1)
      static let right = Self(rawValue: 2)
      static let up = Self(rawValue: 4)
      static let down = Self(rawValue: 8)
  }
  @MainActor class UIView {
      weak var parent: UIView?
      var subviews: [UIView] = []
      var accessibilityLabel: String?
      var isFocused = false
      var isHidden = false
      var alpha: CGFloat = 1
      func addSubview(_ view: UIView) { subviews.append(view); view.parent = self }
      func isDescendant(of ancestor: UIView) -> Bool {
          if self === ancestor { return true }
          return parent?.isDescendant(of: ancestor) ?? false
      }
  }
  @MainActor final class UISegmentedControl: UIView {
      var selectedSegmentIndex = 0
      var titles = ["First", "Second"]
      var numberOfSegments: Int { titles.count }
      func titleForSegment(at index: Int) -> String? { titles.indices.contains(index) ? titles[index] : nil }
  }
  @MainActor final class UIFocusSystem {
      static let system = UIFocusSystem()
      var focusedItem: UIView?
      weak var requestedTarget: UIViewController?
      func requestFocusUpdate(to target: UIViewController) { requestedTarget = target }
      func updateFocusIfNeeded() {}
      static func focusSystem(for view: UIView) -> UIFocusSystem? { system }
  }
  @MainActor final class FocusToMenuView: UIView {}
  @MainActor struct UIFocusUpdateContext {
      let focusHeading: UIFocusHeading
      let previouslyFocusedView: UIView?
      let nextFocusedView: UIView?
  }
  @MainActor class UIViewController {
      weak var parent: UIViewController?
      let view = UIView()
      var children: [UIViewController] = []
      func setNeedsFocusUpdate() {}
      func updateFocusIfNeeded() {}
      func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool { true }
  }
  @MainActor final class FeedCollectionViewController: UIViewController {
      var displayDatas: [Int] = []
      var showHeader = false
      func focusCurrentItem() {}
  }
  @MainActor final class FeedFlowBrowserViewController: UIViewController { func requestListFocus() {} }
  @MainActor final class FollowingDynamicsViewController: UIViewController {
      var focusRequests = 0
      func requestListFocus() { focusRequests += 1 }
  }
  @MainActor final class CategoryViewController: UIViewController { func focusDrawer() {} }
  @MainActor final class FollowsViewController: UIViewController {
      let collectionVC = FeedCollectionViewController()
      #{continue_action}
  }
  @MainActor final class SegmentViewController: UIViewController {
      var segmentedControl: UIView?
      let contentView = UIView()
      var currentViewController: UIViewController?
      var currentFeed: FeedCollectionViewController? {
          currentViewController?.children.compactMap { $0 as? FeedCollectionViewController }.first
      }
      private var cachedHoveredTitle: String?
      private var hoverSyncGeneration = 0
      private var prefersContentFocus = false
      func focusTopTabs() {}
      #{empty_submissions}
      #{handoff}
      #{finder}
      func fixturePicker(in view: UIView) -> UISegmentedControl? { nativePicker(in: view) }
      func fixtureMove(_ direction: MoveCommandDirection) { handlePickerMove(direction) }
      func fixtureFocus(_ focused: Bool) { handlePickerFocusChanged(focused) }
      var fixtureActual: String? { actualHoveredTitle() }
      var fixtureCached: String? { cachedHoveredTitle }
      #{focus_method}
  }
  @MainActor final class Notices { var count = 0 }
  @main struct Check {
      @MainActor static func main() async {
          let controller = SegmentViewController()
          let host = UIView()
          let wrapper = UIView()
          let picker = UISegmentedControl()
          let first = UIView()
          let second = UIView()
          first.accessibilityLabel = "First"
          second.accessibilityLabel = "Second"
          host.addSubview(wrapper)
          wrapper.addSubview(picker)
          let segments = UIView()
          picker.addSubview(segments)
          segments.addSubview(first)
          segments.addSubview(second)
          controller.segmentedControl = host
          assert(controller.fixturePicker(in: host) === picker)
          let sidebar = UIView()
          let notices = Notices()
          let token = NotificationCenter.default.addObserver(forName: EVENT_COLLECTION_TO_SHOW_MENU, object: nil, queue: nil) { _ in
              MainActor.assumeIsolated { notices.count += 1 }
          }
          defer { NotificationCenter.default.removeObserver(token) }
          func move(_ heading: UIFocusHeading, _ from: UIView?, _ to: UIView?) -> Bool {
              controller.shouldUpdateFocus(in: .init(focusHeading: heading, previouslyFocusedView: from, nextFocusedView: to))
          }
          // No SDK context at the first boundary: the command fallback must work.
          func drain() async {
              await withCheckedContinuation { continuation in
                  DispatchQueue.main.async { continuation.resume() }
              }
          }
          picker.selectedSegmentIndex = 1
          UIFocusSystem.system.focusedItem = picker
          picker.isFocused = true
          first.isFocused = true
          assert(controller.fixtureActual == "First")
          controller.fixtureFocus(true)
          await drain()
          assert(controller.fixtureCached == "First")
          controller.fixtureMove(.left)
          assert(notices.count == 1 && controller.fixtureCached == nil)
          // Unknown baseline fails closed, then the next stable boundary can exit.
          controller.fixtureMove(.left)
          assert(notices.count == 1 && controller.fixtureCached == "First")
          controller.fixtureMove(.left)
          assert(notices.count == 2)
          picker.selectedSegmentIndex = 0
          first.isFocused = false
          second.isFocused = true
          controller.fixtureFocus(true)
          await drain()
          assert(controller.fixtureCached == "Second", "entry must sample hover, not selection")
          // The SDK has already moved Second -> First before the command callback.
          first.isFocused = true
          second.isFocused = false
          controller.fixtureMove(.left)
          assert(notices.count == 2 && controller.fixtureCached == "First")
          controller.fixtureMove(.left)
          assert(notices.count == 3)
          first.isFocused = false
          second.isFocused = true
          controller.fixtureMove(.right)
          assert(controller.fixtureCached == "Second")
          first.isFocused = true
          second.isFocused = false
          controller.fixtureMove(.up)
          assert(controller.fixtureCached == "First" && notices.count == 3)
          controller.fixtureFocus(true)
          controller.fixtureFocus(false)
          await drain()
          assert(controller.fixtureCached == nil, "focus loss invalidates queued entry sample")
          controller.fixtureFocus(true)
          controller.fixtureMove(.right)
          first.isFocused = false
          second.isFocused = true
          await drain()
          assert(controller.fixtureCached == "First", "queued sample must not overwrite a newer command")
          controller.fixtureFocus(true)
          await drain()
          assert(controller.fixtureCached == "Second", "return samples actual hover")
          UIFocusSystem.system.focusedItem = sidebar
          controller.fixtureMove(.down)
          assert(controller.fixtureCached == nil)
          let dynamics = FollowingDynamicsViewController()
          controller.currentViewController = dynamics
          controller.fixtureMove(.down)
          assert(dynamics.focusRequests == 1, "Dynamics supports Down even without a hovered segment title")
          controller.fixtureMove(.left)
          assert(notices.count == 3, "stale descendants outside picker cannot exit")
          UIFocusSystem.system.focusedItem = picker
          second.isFocused = false
          assert(controller.fixtureActual == nil, "whole picker alone is insufficient")
          first.isFocused = true
          second.accessibilityLabel = "First"
          picker.titles = ["First", "First"]
          assert(controller.fixtureActual == nil, "duplicate titles fail closed")
          picker.titles = ["First", "Second"]
          second.accessibilityLabel = "Second"
          first.isHidden = true
          assert(controller.fixtureActual == nil, "hidden segments fail closed")
          assert(move(.left, picker, picker) && notices.count == 3, "contexts do not classify Left")
          let listOwner = UIViewController()
          let singleCardFeed = FeedCollectionViewController()
          listOwner.children = [singleCardFeed]
          controller.currentViewController = listOwner
          assert(move(.down, first, nil), "empty lists retain SDK routing")
          singleCardFeed.displayDatas = [1]
          assert(!move(.down, first, nil), "a single left-aligned card gets explicit downward handoff")
          assert(move(.down, first, sidebar), "an SDK content candidate is not overridden")
          await drain()
          let submissions = FollowsViewController()
          submissions.children = [submissions.collectionVC]
          controller.currentViewController = submissions
          let system = UIFocusSystem.system
          assert(move(.down, first, nil), "an empty submissions tab without Continue retains SDK routing")
          submissions.collectionVC.showHeader = true
          assert(!move(.down, first, nil), "Down must enter zero-card submissions when Continue is visible")
          await drain()
          assert(system.requestedTarget === submissions.collectionVC, "the grid hosting Continue is the explicit target")
          system.requestedTarget = nil
          controller.fixtureMove(.down)
          assert(system.requestedTarget === submissions.collectionVC, "Down command fallback must also enter empty submissions")
          system.requestedTarget = nil
          submissions.collectionVC.displayDatas = [1]
          assert(move(.down, first, sidebar), "populated submissions keep the normal grid focus path")
          assert(system.requestedTarget == nil)
          print("PASS: explicit Down and command fallback reach the zero-card submission Continue target")
          print("PASS: Swift6 extracted production hover cache; entry/return, all directions, SDK post-move sampling, stable boundary, cancellation of deferred samples and fail-closed cases")
      }
  }
SWIFT
Dir.mktmpdir('atv-navigation-focus-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: production focus routing fixture' unless status.success?
end
puts 'NOTE: source/view-tree fixture only; SDK focus-candidate generation and remote boundary exit still require native acceptance; no app build or simulator'
