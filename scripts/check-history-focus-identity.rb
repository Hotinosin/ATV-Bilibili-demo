require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
feed = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
state = File.read("#{root}/BilibiliLive/Component/Feed/FeedGridState.swift").sub('import UIKit', '')
history = File.read("#{root}/BilibiliLive/Module/Personal/HistoryViewController.swift")
abort 'FAIL: History stable UI identity is missing' unless history.include?('historyUIKey') && state.include?('enum FeedUIKey')
wrapper = feed[/struct AnyDispplayData: Hashable, Sendable \{.*?\n}/m]
restore = feed[/    func focusCurrentItem\(.*?\n    }/m]
accessibility = feed[/    private func accessibilityIdentifier\(.*?\n    }/m]&.sub('private ', '')
indices = feed[/                let rank = .*?\n                let localIndex = .*?\n/]
direction = feed[/                    \.onMoveCommand \{ direction in\n(.*?)\n                    \}/m, 1]
abort 'FAIL: production direction logic missing' unless indices && direction
abort 'FAIL: production restore/accessibility methods missing' unless restore && accessibility
history = history.lines.reject { |line| line.start_with?('import ') }.join
abort 'FAIL: grid must use stable identity for views, focus and scrolling' unless feed.include?('id: \\.uiKey') && feed.include?('.focused($focused, equals: entry.uiKey)') && feed.include?('proxy.scrollTo(state.uiKey(for: target)')
swift = <<~SWIFT
  import Foundation
  protocol DisplayData: Hashable, Sendable { var pic: URL? { get } }
  enum FeedDisplayStyle { case normal }
  struct UIEdgeInsets { var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0 }
  #{wrapper}
  #{state}
  #{accessibility}
  enum MoveCommandDirection { case left, right, up, down }
  @MainActor func edges(state: FeedGridState, items: ArraySlice<AnyDispplayData>, item: AnyDispplayData, columns: Int, direction: MoveCommandDirection) -> (Int, Int) {
      struct Style { let feedColCount: Int }; let style = Style(feedColCount: columns)
      var left = 0, top = 0
      func onLeftEdge() { left += 1 }
      func onTopEdge() { top += 1 }
      #{indices}
      #{direction}
      return (left, top)
  }
  struct HistoryData: DisplayData {
      struct Bangumi: Hashable, Sendable {
          struct Season: Hashable, Sendable { let season_id: Int? }
          let ep_id: Int?; var season: Season? = nil
      }
      let aid: Int; var cid: Int?; var progress: Int = 0; var view_at: Int = 0
      var bangumi: Bangumi? = nil
      var pic: URL? { nil }
  }
  @MainActor class UIViewController {
      struct View { var window: Int? = 1 }
      var view = View(), isViewLoaded = true
      var presentedViewController: UIViewController?
      func viewDidLoad() {}
      func viewWillAppear(_ animated: Bool) {}
      func viewDidAppear(_ animated: Bool) {}
      func viewWillDisappear(_ animated: Bool) {}
  }
  @MainActor final class FeedCollectionViewController {
      let state = FeedGridState()
      var identityProvider: ((AnyDispplayData) -> FeedUIKey)? {
          get { state.identityProvider }
          set { state.identityProvider = newValue }
      }
      var showHeader = true, contentInset = UIEdgeInsets()
      var didSelectToLastLeft: (() -> Void)?, didSelect: ((any DisplayData) -> Void)?
      var displayDatas: [any DisplayData] {
          get { state.items.map { $0.data } }
          set { state.replace(displayData: newValue) }
      }
      var restored: [FeedUIKey] {
          guard let key = state.lastFocusedKey else { return [] }
          return Array(repeating: key, count: state.focusRequest)
      }
      func show(in owner: UIViewController) {}
      #{restore}
  }
  @MainActor enum SegmentViewController { static let contentTopInset: CGFloat = 120 }
  @MainActor final class VideoDetailViewController {
      static func create(epid: Int) -> VideoDetailViewController { Self() }
      static func create(seasonId: Int) -> VideoDetailViewController { Self() }
      static func create(aid: Int, cid: Int) -> VideoDetailViewController { Self() }
      func setHistoryProgress(_ history: HistoryData) {}
      func present(from owner: UIViewController) {}
  }
  @MainActor protocol BLTabBarContentVCProtocol { func reloadData() }
  @MainActor enum WebRequest {
      static var requests: [@MainActor @Sendable ([HistoryData]) -> Void] = []
      static func requestHistory(complete: (@MainActor @Sendable ([HistoryData]) -> Void)?) {
          if let complete { requests.append(complete) }
      }
  }
  #{history}
  @main struct Check {
      @MainActor static func main() {
          let old = HistoryData(aid: 10, cid: 20)
          var updated = old; updated.progress = 900; updated.view_at = 100
          let controller = HistoryViewController(); controller.viewDidLoad()
          let grid = controller.collectionVC.state
          let a = AnyDispplayData(data: old), b = AnyDispplayData(data: updated)
          assert(a != b, "metadata must retain full equality")
          assert(grid.uiKey(for: a) == grid.uiKey(for: b))
          assert(accessibilityIdentifier(for: grid.uiKey(for: a), rank: 1) == accessibilityIdentifier(for: grid.uiKey(for: b), rank: 5))
          assert(accessibilityIdentifier(for: .value(a), rank: 5) == "feed.item.5")
          assert(grid.uiKey(for: a) != grid.uiKey(for: AnyDispplayData(data: HistoryData(aid: 10, cid: 21))))
          let episode = HistoryData(aid: 11, cid: 22, bangumi: .init(ep_id: 99))
          var otherEpisode = episode; otherEpisode.bangumi = .init(ep_id: 100)
          assert(grid.uiKey(for: AnyDispplayData(data: episode)) != grid.uiKey(for: AnyDispplayData(data: otherEpisode)))
          var sameEpisode = episode; sameEpisode.progress = 700
          assert(grid.uiKey(for: AnyDispplayData(data: episode)) == grid.uiKey(for: AnyDispplayData(data: sameEpisode)))
          let missingCID = HistoryData(aid: 10, cid: nil)
          let invalidCID = HistoryData(aid: 10, cid: 0)
          assert(grid.uiKey(for: AnyDispplayData(data: missingCID)) == grid.uiKey(for: AnyDispplayData(data: invalidCID)))
          assert(grid.uiKey(for: a) != grid.uiKey(for: AnyDispplayData(data: missingCID)))
          let invalid = AnyDispplayData(data: HistoryData(aid: 0, cid: nil))
          assert(grid.uiKey(for: invalid) == .value(invalid))
          grid.replace(displayData: [updated, old, episode])
          assert(grid.items.count == 2 && (grid.items[0].data as! HistoryData).progress == 900)
          grid.lastFocusedKey = grid.uiKey(for: a)
          grid.replace(displayData: [episode, updated])
          assert(grid.lastFocusedKey == grid.uiKey(for: grid.items[0]), "replacement resets grid focus to first item")
          assert(grid.focusFirstOnScroll, "replacement restores focus through scroll-to-top")
          grid.lastFocusedKey = grid.uiKey(for: a) // History supplies the saved return key.
          assert((grid.focusTarget?.data as? HistoryData)?.progress == 900 && grid.rank(for: grid.focusTarget!) == 2)
          grid.replace(displayData: [episode])
          assert(grid.focusTarget == grid.items.first, "evicted source falls back safely")
          grid.replace(displayData: [])
          assert(grid.focusTarget == nil)
          grid.appendData(displayData: [updated, old, episode], replacing: true)
          assert(grid.items.count == 2 && (grid.items[0].data as! HistoryData).progress == 900)
          let ordinary = FeedGridState()
          ordinary.replace(displayData: [old, updated])
          assert(ordinary.items.count == 2 && ordinary.uiKey(for: a) != ordinary.uiKey(for: b))
          for columns in [2, 3, 4, 5] {
              ordinary.replace(displayData: (1...30).map { HistoryData(aid: $0, cid: $0) })
              ordinary.oldRecommendationsStartIndex = columns + 1
              ordinary.showHeader = false
              for items in [ordinary.newItems, ordinary.oldItems] {
                  for index in 0..<items.count {
                      let item = items[items.startIndex + index]
                      assert(edges(state: ordinary, items: items, item: item, columns: columns, direction: .left).0 == (index % columns == 0 ? 1 : 0))
                      let expectedTop = items.first == ordinary.items.first && index < columns
                      assert(edges(state: ordinary, items: items, item: item, columns: columns, direction: .up).1 == (expectedTop ? 1 : 0))
                  }
              }
          }
          controller.viewWillAppear(false); controller.viewDidAppear(false)
          WebRequest.requests.removeFirst()([old])
          assert(controller.collectionVC.restored.isEmpty, "initial load must not steal focus")
          controller.goDetail(with: old); controller.viewWillDisappear(false)
          controller.viewWillAppear(false)
          let stale = WebRequest.requests.removeFirst()
          controller.reloadData()
          let fresh = WebRequest.requests.removeFirst()
          fresh([episode, updated]); stale([old])
          assert((grid.items.last?.data as? HistoryData)?.progress == 900)
          assert(controller.collectionVC.restored.isEmpty, "wait for appearance")
          controller.viewDidAppear(false)
          assert(controller.collectionVC.restored == [grid.uiKey(for: a)])
          controller.viewDidAppear(false); controller.reloadData()
          WebRequest.requests.removeFirst()([updated])
          assert(controller.collectionVC.restored.count == 1, "return restoration is consumed once")
          controller.goDetail(with: updated); controller.viewWillDisappear(false)
          controller.viewWillAppear(false); controller.viewDidAppear(false)
          WebRequest.requests.removeFirst()([updated])
          assert(controller.collectionVC.restored.count == 2, "response after appearance also restores")
          controller.reloadData(); let hidden = WebRequest.requests.removeFirst()
          controller.viewWillDisappear(false); hidden([old])
          assert((grid.items.first?.data as? HistoryData)?.progress == 900)
          controller.goDetail(with: updated); controller.viewWillAppear(false); controller.viewDidAppear(false)
          controller.presentedViewController = UIViewController()
          WebRequest.requests.removeFirst()([updated])
          assert(controller.collectionVC.restored.count == 2, "modal blocks restoration")
          controller.presentedViewController = nil; controller.viewDidAppear(false)
          assert(controller.collectionVC.restored.count == 3)
          print("PASS: extracted History/Feed stable identity, metadata, deduplication, reorder, generation and one-shot return restoration")
      }
  }
SWIFT
Dir.mktmpdir('atv-history-focus-') do |dir|
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: History focus identity behavior' unless status.success?
end
