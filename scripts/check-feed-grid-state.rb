require 'open3'
require 'tmpdir'
root = File.expand_path('..', __dir__)
path = "#{root}/BilibiliLive/Component/Feed/FeedGridState.swift"
abort 'FAIL: production SwiftUI feed state missing' unless File.exist?(path)
state = File.read(path).sub('import UIKit', '')
feed = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
abort 'FAIL: top anchor must precede padded lazy content' unless feed.index('.id("feed.top")') < feed.index('LazyVStack(alignment:')
segment = File.read("#{root}/BilibiliLive/Component/SegmentViewController.swift")
back = segment[/func handleBackNavigation\(\).*?(?=private func focusImmersiveContent)/m]
abort 'FAIL: back must restore content top before tabs' unless back&.include?('currentFeed?.returnToContentTopIfNeeded() == true')
wrapper = feed[/struct AnyDispplayData: Hashable, Sendable \{.*?\n}/m]
abort 'FAIL: production identity missing' unless wrapper
swift = <<~SWIFT
  import Foundation
  protocol DisplayData: Hashable, Sendable { var pic: URL? { get } }
  enum FeedDisplayStyle { case normal }
  struct UIEdgeInsets { var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0 }
  #{wrapper}
  #{state}
  struct Item: DisplayData { let id: Int; var pic: URL? { nil } }
  @main struct Check {
      @MainActor static func main() {
          let grid = FeedGridState()
          var publications = 0
          let token = grid.$items.sink { _ in publications += 1 }
          grid.appendData(displayData: (0..<20).map { Item(id: $0) })
          assert(grid.items.count == 20 && !grid.finished)
          publications = 0
          grid.appendData(displayData: Array(repeating: Item(id: 19), count: 20))
          assert(publications == 0 && grid.items.count == 20)
          grid.appendData(displayData: (20..<40).map { Item(id: $0) })
          assert(grid.items.count == 40)
          grid.oldRecommendationsStartIndex = 2
          assert(grid.newItems.count == 2 && grid.oldItems.count == 38)
          assert(grid.rank(for: grid.items[2]) == 1)
          grid.replace(displayData: (0..<20).map { Item(id: $0) })
          assert(grid.items.count == 20 && !grid.finished)
          grid.scrollOffset = 800
          grid.lastFocusedKey = grid.uiKey(for: grid.items[15])
          let refreshScroll = grid.scrollRequest
          grid.appendData(displayData: (40..<60).map { Item(id: $0) }, replacing: true)
          assert(grid.scrollRequest == refreshScroll + 1 && grid.focusFirstOnScroll)
          assert(grid.lastFocusedKey == grid.items.first.map { grid.uiKey(for: $0) })
          grid.appendData(displayData: [])
          assert(grid.finished)
          let short = FeedGridState()
          short.pageSize = 1
          var requests = 0
          short.loadMore = { requests += 1 }
          short.appendData(displayData: [Item(id: 1)], replacing: true)
          assert(!short.finished && requests == 1)
          short.requestMore(for: short.items[0])
          assert(requests == 1, "in-flight request must coalesce")
          short.finishLoading()
          short.requestMore(for: short.items[0])
          assert(requests == 2)
          let before = short.scrollRequest
          short.scrollToTop(focusFirst: false)
          assert(short.scrollRequest == before + 1 && !short.focusFirstOnScroll)
          short.scrollToTop(focusFirst: true)
          assert(short.focusFirstOnScroll)
          withExtendedLifetime(token) {}
          print("PASS: production SwiftUI feed preserves identity, publication, old split, pagination and non-stealing filter reset")
      }
  }
SWIFT
Dir.mktmpdir('atv-feed-grid-state-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: SwiftUI feed state' unless status.success?
end
