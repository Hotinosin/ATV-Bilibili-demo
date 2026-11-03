require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
shared = File.read("#{root}/BilibiliLive/Component/View/HorizontalChoiceRow.swift")
cinema = File.read("#{root}/BilibiliLive/Module/Personal/FollowBangumiViewController.swift")
views = cinema[/@MainActor\nprivate final class CinemaFiltersState:.*?(?=struct CinemaIndexItem:)/m]
apply = cinema[/    private func applyFilter\(.*?\n    \}/m]
update = cinema[/    private func updateFilterSelection\(.*?\n    \}/m]
abort 'FAIL: production selection implementation missing' unless views && apply && update
abort 'FAIL: selection must update state without replacing the hosted view' if cinema.include?('filterHost.rootView =')
abort 'FAIL: filters must be inline SwiftUI grid content' unless cinema.include?('collectionVC.setHeader(filterView)') && !cinema.include?('filterHost')
swift = <<~SWIFT
  import UIKit
  import SwiftUI
  enum BangumiInfo {
      struct Season { let season_id: Int; let season_title: String? }
  }
  #{shared}
  #{views}
  @MainActor private final class FilterProbe {
      var order: String?
      var filters: [String: String] = [:]
      let filterState = CinemaFiltersState()
      var reloads = 0
      func reloadFilteredData() { reloads += 1 }
      #{apply.sub('private func', 'func')}
      #{update}
  }
  @main struct Check {
      @MainActor static func main() {
          let filter = FilterProbe()
          assert(filter.order == nil && filter.filterState.selection.isEmpty)
          filter.applyFilter(field: "order", keyword: "4")
          filter.applyFilter(field: "style_id", keyword: "horror")
          filter.applyFilter(field: "area", keyword: "japan")
          assert(filter.filterState.selection == ["order": "4", "style_id": "horror", "area": "japan"])
          filter.applyFilter(field: "style_id", keyword: "-1")
          assert(filter.filterState.selection == ["order": "4", "area": "japan"] && filter.reloads == 4)
          let season = SeasonSelectionState()
          season.update([.init(season_id: 12, season_title: nil), .init(season_id: 13, season_title: "Season 13")], selected: 13)
          assert(season.choices.map(\\.id) == ["13", "12"] && season.selected == "13")
          assert(season.choices[1].title == "季 12")
          let host = UIHostingController(rootView: SeasonSelectionView(state: season, onSelect: { _ in }))
          host.loadViewIfNeeded()
          host.view.frame = CGRect(x: 0, y: 0, width: 1500, height: 68)
          host.view.layoutIfNeeded()
          let size = host.sizeThatFits(in: CGSize(width: 1500, height: 68))
          assert(size.width.isFinite && size.height.isFinite && size.height > 0)
          season.update([.init(season_id: 13, season_title: "Season 13"), .init(season_id: 12, season_title: nil)], selected: 12)
          assert(season.selected == "12" && season.choices.map(\\.id) == ["13", "12"])
          season.update([.init(season_id: 999, season_title: "第2季"), .init(season_id: 1, season_title: "第13季"), .init(season_id: 900, season_title: "精编版"), .init(season_id: 300, season_title: "第12季"), .init(season_id: 800, season_title: "第11季")], selected: 1)
          assert(season.choices.map(\\.id) == ["1", "300", "800", "999", "900"], "season numbers, not IDs, determine descending order")
          print("PASS: actual cumulative filters, initial featured ordering, season order/selection and native SwiftUI hosting")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-swiftui-selection-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: SwiftUI selection compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', ENV.fetch('SIMULATOR_UDID', 'booted'), binary)
    puts output
    abort 'FAIL: SwiftUI selection runtime' unless status.success?
  end
end
puts 'PASS: actual SwiftUI selection compiles under Swift 6'
