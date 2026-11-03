require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
state = File.read("#{root}/BilibiliLive/Component/Feed/FeedGridState.swift").sub('import UIKit', '')
wrapper = source[/struct AnyDispplayData: Hashable, Sendable \{.*?\n}/m]
display_protocol = source[/protocol DisplayData:.*?\n}/m]
display_defaults = source[/extension DisplayData \{.*?\n}/m]
abort 'FAIL: feed implementation not found' unless wrapper && display_protocol && display_defaults
recommendation = File.read("#{root}/BilibiliLive/Module/ViewController/MobileRecommendViewController.swift")
reload = recommendation[/    override func applyReloadedData.*?\n    }/m]
abort 'FAIL: recommendation reload missing' unless reload
reload = reload.sub('override ', '').gsub('ApiRequest.FeedResp.Items', 'Item')

swift = <<~SWIFT
  import Foundation
  protocol AvatarProviding { var avatar: URL? { get } }
  struct DisplayOverlay { }
  enum FeedDisplayStyle { case normal }
  struct UIEdgeInsets {
      var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
  }
  #{display_protocol}
  #{display_defaults}
  struct Item: DisplayData {
      let id: Int
      var param: Int { id }
      var title: String { String(id) }
      var ownerName: String { "owner" }
      var pic: URL? { nil }
  }
  #{wrapper}
  #{state}
  @MainActor final class RecommendationProbe {
      final class Collection {
          var displayDatas: [any DisplayData] = []
          var oldRecommendationsStartIndex: Int?
      }
      let collectionVC = Collection()
      private let oldRecommendationLimit = 500
      #{reload}
  }
  @main struct Check {
      @MainActor static func main() {
          let recommendations = RecommendationProbe()
          recommendations.collectionVC.displayDatas = (0..<1000).map { Item(id: $0) }
          recommendations.applyReloadedData([Item(id: 1000), Item(id: 5)])
          precondition(recommendations.collectionVC.displayDatas.count == 501)
          precondition(recommendations.collectionVC.displayDatas.first?.title == "1000")
          precondition(recommendations.collectionVC.displayDatas.last?.title == "499")
          precondition(recommendations.collectionVC.oldRecommendationsStartIndex == 1)
          recommendations.applyReloadedData([Item(id: 1000)])
          precondition(recommendations.collectionVC.displayDatas.count == 500)
          precondition(recommendations.collectionVC.oldRecommendationsStartIndex == nil)
          for count in [1000, 5000, 10000] {
              let probe = FeedGridState()
              let items: [any DisplayData] = (0..<count).map { Item(id: $0) }
              let start = ContinuousClock.now
              probe.appendData(displayData: items)
              let elapsed = start.duration(to: .now).components
              let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
              print("Synthetic macOS SwiftUI state, \\(count) items: \\(String(format: "%.2f", milliseconds)) ms")
              var publications = 0
              let token = probe.$items.dropFirst().sink { _ in publications += 1 }
              probe.appendData(displayData: Array(items.suffix(20)))
              precondition(publications == 0, "unchanged page published items")
              precondition(!probe.finished, "full duplicate page must not end pagination")
              probe.appendData(displayData: [])
              precondition(publications == 0 && probe.finished, "empty page semantics changed")
              withExtendedLifetime(token) {}
          }
          for count in [100, 1000, 5000, 10000] {
              var durations: [Double] = []
              for _ in 0..<30 {
                  let probe = FeedGridState()
                  probe.appendData(displayData: (0..<count).map { Item(id: $0) })
                  let page: [any DisplayData] = (count..<(count + 20)).map { Item(id: $0) }
                  let start = ContinuousClock.now
                  probe.appendData(displayData: page)
                  let elapsed = start.duration(to: .now).components
                  durations.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
                  precondition(probe.items.count == count + 20)
              }
              durations.sort()
              print("Synthetic macOS append 20, retained \\(count): median \\(String(format: "%.2f", durations[15])) ms, p95 \\(String(format: "%.2f", durations[28])) ms; excludes SwiftUI rendering/images")
          }
          let split = FeedGridState()
          split.oldRecommendationsStartIndex = 2
          split.appendData(displayData: (0..<20).map { Item(id: $0) })
          split.appendData(displayData: [Item(id: 20), Item(id: 20), Item(id: 21)])
          precondition(split.newItems.count == 2 && split.oldItems.count == 20)
          let refresh = FeedGridState()
          refresh.appendData(displayData: [Item(id: 99)])
          refresh.appendData(displayData: (0..<20).map { Item(id: $0) }, replacing: true)
          precondition(!refresh.finished && refresh.items.map { ($0.data as? Item)?.id } == Array(0..<20))
          refresh.appendData(displayData: [], replacing: true)
          precondition(refresh.finished && refresh.items.isEmpty)
          let small = FeedGridState()
          small.pageSize = 1
          small.appendData(displayData: [Item(id: 0)])
          var requests = 0
          small.loadMore = { requests += 1 }
          small.appendData(displayData: [Item(id: 0)])
          precondition(requests == 1 && small.isLoading)
          print("PASS: duplicate/empty pages skip item publication; pagination and old recommendations remain correct")
      }
  }
SWIFT
Dir.mktmpdir('atv-feed-state-benchmark-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: feed state regression' unless status.success?
end
