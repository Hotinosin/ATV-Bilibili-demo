require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
storage = source[/    private var _displayData = \[AnyDispplayData\]\(\) \{.*?\n    }/m]
append = source[/    func appendData\(displayData:.*?\n    }/m]
wrapper = source[/struct AnyDispplayData: Hashable, Sendable \{.*?\n}/m]
display_protocol = source[/protocol DisplayData:.*?\n}/m]
display_defaults = source[/extension DisplayData \{.*?\n}/m]
abort 'FAIL: feed implementation not found' unless storage && append && wrapper

swift = <<~SWIFT
  import AppKit
  import Foundation
  protocol AvatarProviding { var avatar: URL? { get } }
  struct DisplayOverlay { }
  #{display_protocol}
  #{display_defaults}
  struct Item: DisplayData {
      let id: Int
      var title: String { String(id) }
      var ownerName: String { "owner" }
      var pic: URL? { nil }
  }
  #{wrapper}
  enum Section { case main, oldRecommendations }
  final class DataSource {
      var applications = 0
      var latest = NSDiffableDataSourceSnapshot<Section, AnyDispplayData>()
      func apply(_ snapshot: NSDiffableDataSourceSnapshot<Section, AnyDispplayData>) {
          applications += 1
          latest = snapshot
      }
  }
  final class FeedProbe {
      let dataSource = DataSource()
      var oldRecommendationsStartIndex: Int?
      var isLoading = false
      var finished = false
      var pageSize = 20
      var loadMore: (() -> Void)?
      #{storage}
      #{append}
  }
  for count in [1000, 5000, 10000] {
      let probe = FeedProbe()
      let items: [any DisplayData] = (0..<count).map { Item(id: $0) }
      let start = Date()
      probe.appendData(displayData: items)
      let milliseconds = Date().timeIntervalSince(start) * 1000
      print("Synthetic macOS snapshot construction, \\(count) items: \\(String(format: "%.2f", milliseconds)) ms")
      probe.dataSource.applications = 0
      let duplicatePage = Array(items.suffix(20))
      probe.appendData(displayData: duplicatePage)
      precondition(probe.dataSource.applications == 0, "unchanged page applied a snapshot")
      precondition(!probe.finished, "full duplicate page must not end pagination")
      probe.appendData(displayData: [])
      precondition(probe.dataSource.applications == 0 && probe.finished, "empty page semantics changed")
  }
  let split = FeedProbe()
  split.oldRecommendationsStartIndex = 2
  split.appendData(displayData: (0..<20).map { Item(id: $0) })
  split.dataSource.applications = 0
  split.appendData(displayData: [Item(id: 20), Item(id: 20), Item(id: 21)])
  precondition(split.dataSource.applications == 1)
  precondition(split.dataSource.latest.numberOfItems(inSection: .main) == 2)
  precondition(split.dataSource.latest.numberOfItems(inSection: .oldRecommendations) == 20)
  let refresh = FeedProbe()
  refresh.appendData(displayData: [Item(id: 99)])
  refresh.dataSource.applications = 0
  refresh.appendData(displayData: (0..<20).map { Item(id: $0) }, replacing: true)
  precondition(refresh.dataSource.applications == 1 && !refresh.finished)
  precondition(refresh.dataSource.latest.itemIdentifiers.map { ($0.data as? Item)?.id } == Array(0..<20))
  refresh.dataSource.applications = 0
  refresh.appendData(displayData: [], replacing: true)
  precondition(refresh.dataSource.applications == 1 && refresh.finished)
  precondition(refresh.dataSource.latest.numberOfItems == 0)
  let small = FeedProbe()
  small.pageSize = 1
  small.appendData(displayData: [Item(id: 0)])
  var requests = 0
  small.loadMore = { requests += 1 }
  small.appendData(displayData: [Item(id: 0)])
  precondition(requests == 1 && small.isLoading)
  print("PASS: duplicate/empty pages skip snapshots; pagination and old recommendations remain correct")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: feed snapshot regression' unless status.success?
