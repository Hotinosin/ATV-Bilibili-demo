require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
feed = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
state_source = File.read("#{root}/BilibiliLive/Component/Feed/FeedGridState.swift")
button = feed[/            ForEach\(items.*?(?=                    \.onLongPressGesture)/m]
abort 'FAIL: production Button direction region missing' unless button
indices = button[/                let rank = .*?\n                let localIndex = .*?\n/]
direction = button[/                    \.onMoveCommand \{ direction in\n(.*?)\n                    \}/m, 1]
rank_methods = [state_source[/    var splitIndex: Int\? \{.*?(?=    func uiKey\()/m],
                state_source[/    private func rebuildRanks\(\) \{.*?(?=    func replace\()/m]].compact.join
abort 'FAIL: production direction/index/rank logic missing' unless indices && direction && rank_methods
abort 'FAIL: direction handler must not read mutable focused state' if direction.match?(/\bfocused\b/)

swift = <<~SWIFT
  import Foundation
  struct AnyDispplayData: Hashable, Sendable {
      let id: Int
      var data: Self { self }
      var pic: URL? { nil }
  }
  enum MoveCommandDirection { case left, right, up, down }
  struct Style { let feedColCount: Int }
  @MainActor final class FeedGridState {
      var items: [AnyDispplayData] = []
      var oldRecommendationsStartIndex: Int?
      var backgroundURL: URL?
      var header: Int?
      var headerText = ""
      var showHeader = false
      var hasBanner = false
      private var ranks: [AnyDispplayData: Int] = [:]
      #{rank_methods}
      func configure(count: Int, split: Int?) {
          items = (0..<count).map { AnyDispplayData(id: $0) }
          oldRecommendationsStartIndex = split
          rebuildRanks()
      }
  }
  @MainActor final class Fixture {
      let state = FeedGridState()
      var focused: AnyDispplayData?
      var left = 0
      var top = 0
      func onLeftEdge() { left += 1 }
      func onTopEdge() { top += 1 }
      func handler(items: ArraySlice<AnyDispplayData>, item: AnyDispplayData, style: Style) -> (MoveCommandDirection) -> Void {
          #{indices}
          return { [self] direction in
              #{direction}
          }
      }
      func verify(_ items: ArraySlice<AnyDispplayData>, index: Int, columns: Int,
                  direction: MoveCommandDirection, exits: Bool, tops: Bool) {
          let beforeLeft = left
          let beforeTop = top
          let source = items[items.startIndex + index]
          let callback = handler(items: items, item: source, style: Style(feedColCount: columns))
          // Deliberately disagree with the event source before dispatch.
          focused = state.items.first
          callback(direction)
          assert(left - beforeLeft == (exits ? 1 : 0), "wrong Left boundary for local index \\(index)")
          assert(top - beforeTop == (tops ? 1 : 0), "wrong Up boundary for local index \\(index)")
      }
  }
  @main struct Check {
      @MainActor static func main() {
          let f = Fixture()
          for columns in [2, 3, 4, 5] {
              let split = columns + 1 // Deliberately not a complete row.
              f.state.configure(count: split + columns * 3, split: split)
              let fresh = f.state.newItems
              let old = f.state.oldItems
              assert(f.state.rank(for: fresh.first!) == 1)
              assert(f.state.rank(for: old.first!) == 1, "production old-grid ranks restart")
              f.verify(fresh, index: 1, columns: columns, direction: .left, exits: false, tops: false)
              f.verify(fresh, index: 0, columns: columns, direction: .left, exits: true, tops: false)
              f.verify(old, index: 0, columns: columns, direction: .left, exits: true, tops: false)
              f.verify(old, index: 1, columns: columns, direction: .left, exits: false, tops: false)
              f.verify(old, index: columns, columns: columns, direction: .left, exits: true, tops: false)
              f.verify(fresh, index: 0, columns: columns, direction: .up, exits: false, tops: true)
              f.verify(fresh, index: columns - 1, columns: columns, direction: .up, exits: false, tops: true)
              f.verify(fresh, index: columns, columns: columns, direction: .up, exits: false, tops: false)
              f.verify(old, index: 0, columns: columns, direction: .up, exits: false, tops: false)
              f.verify(old, index: columns - 1, columns: columns, direction: .up, exits: false, tops: false)
              for (header, banner) in [(true, false), (false, true), (true, true)] {
                  f.state.showHeader = header
                  f.state.headerText = header ? "Header" : ""
                  f.state.hasBanner = banner
                  f.verify(fresh, index: 0, columns: columns, direction: .up, exits: false, tops: false)
              }
              f.state.showHeader = false
              f.state.hasBanner = false
              f.verify(fresh, index: 0, columns: columns, direction: .right, exits: false, tops: false)
              f.verify(fresh, index: 0, columns: columns, direction: .down, exits: false, tops: false)
              f.state.configure(count: columns * 3, split: nil)
              assert(f.state.oldItems.isEmpty)
              f.verify(f.state.newItems, index: 1, columns: columns, direction: .left, exits: false, tops: false)
          }
          print("PASS: Swift6 production Button direction closure/index/ranks; multiple columns, uneven split, old/new boundaries, header/banner and source-rank2 Left with focused-rank1")
      }
  }
SWIFT
Dir.mktmpdir('atv-feed-direction-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: production feed direction fixture' unless status.success?
end
puts 'NOTE: host stub fixture verifies production decision logic, not SDK event-source dispatch, rapid/held remote input, UI layout or native drawer handoff; no App build/UI'
