require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
feed = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
prune = feed[/\.onChange\(of: state\.items\.map \{ state\.uiKey\(for: \$0\) \}\) \{ _, keys in\n(.*?)\n            \}/m, 1]
disappear = feed[/\.onDisappear \{ (cardFrames\.removeValue\(forKey: entry\.uiKey\)) \}/, 1]
abort 'FAIL: list replacement must prune stale frame keys' unless prune
abort 'FAIL: disappeared cards must release their frame keys' unless disappear
abort 'FAIL: selection must capture transition frame before dismissal' unless feed.include?('Button { onSelect(item.data, cardFrames[entry.uiKey]) }')
swift = <<~SWIFT
  import Foundation
  import CoreGraphics
  // Values stand in for FeedUIKey; execute the actual SwiftUI callback bodies.
  var cardFrames: [Int: CGRect] = [:]
  @MainActor func replace(_ keys: [Int]) {
      #{prune}
  }
  struct Entry { var uiKey: Int }
  @MainActor func disappear(_ entry: Entry) { #{disappear} }
  let frame = CGRect(x: 20, y: 30, width: 320, height: 180)
  for page in 0..<1000 {
      let keys = Array((page * 20)..<(page * 20 + 20))
      replace(keys)
      for key in keys { cardFrames[key] = frame }
      assert(cardFrames.count == 20, "replacement retained previous models")
      let capturedTransitionFrame = cardFrames[keys[0]]
      disappear(Entry(uiKey: keys[0]))
      assert(cardFrames.count == 19 && capturedTransitionFrame == frame)
  }
  let retained = cardFrames.keys.sorted()
  replace(retained + [99999])
  assert(cardFrames.count == retained.count, "append must retain visible frames")
  replace([])
  assert(cardFrames.isEmpty)
  print("PASS: production frame callbacks bound 1000 replacements, release disappearing cards and preserve captured transitions")
SWIFT
Dir.mktmpdir('atv-audit-feed-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  abort output unless status.success?
  puts output
end
