require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift")
methods = source[/    private func updatePlayerCharpter.*?\n}\n/m] or abort 'Missing chapter implementation'
methods = methods.sub(/\n}\n\z/, '').gsub('private func', 'func')
metadata = File.read("#{root}/BilibiliLive/Component/Player/AVPlayerMetaUtils.swift")[/    static func createMetadataItem.*?\n    \}/m] or abort 'Missing metadata helper'
model = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/    struct ViewPoint:.*?\n    \}/m] or abort 'Missing chapter model'
online = source[/final class VideoOnlineCountPlugin:.*?\n}\n/m] or abort 'Missing online-count plugin'
online_display = source[/@MainActor final class OnlineCountState:.*?(?=final class VideoOnlineCountPlugin)/m] or abort 'Missing online display state'
abort 'Online display must remain SwiftUI and noninteractive' unless online_display.include?('allowsHitTesting(false)') && online_display.include?('font(.system(size: 20))') && !online.include?('UILabel()')
abort 'Online host must be detached on cleanup' unless online.include?('host?.removeFromParent()') && online.include?('host = nil')
# Layout is unrelated to the refresh lifetime under test; keep its actual task/cleanup methods.
online = online.sub(/    func addViewToPlayerOverlay.*?\n    }\n/m, '')
swift = <<~SWIFT
  import AVKit
  import UIKit
  import SwiftUI
  @MainActor protocol CommonPlayerPlugin {}
  @MainActor enum WebRequest {
      struct Response {
          struct Visibility { let total: Bool }
          let total: String
          let show_switch: Visibility
      }
      static var starts = 0, active = 0
      static func requestOnlineCount(aid: Int, cid: Int) async throws -> Response {
          starts += 1; active += 1
          defer { active -= 1 }
          try await Task.sleep(for: .seconds(60))
          return Response(total: "1", show_switch: .init(total: true))
      }
  }
  #{online_display}
  #{online}
  struct PlayerInfo { #{model} }
  enum AVPlayerMetaUtils { #{metadata} }
  extension URL { func addSchemeIfNeed() -> URL { self } }
  extension MainActor {
      static func callSafely(_ body: @MainActor () -> Void) { assumeIsolated { body() } }
  }
  @MainActor final class KingfisherManager {
      static let shared = KingfisherManager()
      var active = 0, peak = 0, starts = 0
      let data = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 9)).image { _ in }.pngData()!
      func retrievePNGData(url: URL, size: CGSize) async throws -> Data {
          active += 1; starts += 1; peak = max(peak, active)
          defer { active -= 1 }
          try await Task.sleep(for: .milliseconds(30))
          return data
      }
  }
  @MainActor final class Probe { #{methods} }
  @main struct Check {
      @MainActor static func main() async {
          let probe = Probe(), manager = KingfisherManager.shared
          let chapters: [PlayerInfo.ViewPoint] = (0..<20).map { index -> PlayerInfo.ViewPoint in
              let start = Double(index * 10)
              let url = URL(string: "https://example.com/\\(index)")
              let data: Data? = index == 0 ? manager.data : nil
              return PlayerInfo.ViewPoint(type: 1, from: start, to: start + 10,
                  content: "Chapter \\(index)", imgUrl: url, imageData: data)
          }
          func item() -> AVPlayerItem { AVPlayerItem(url: URL(fileURLWithPath: "/tmp/chapter-fixture.mp4")) }
          let original = item(), player = AVPlayer()
          player.replaceCurrentItem(with: original)
          await probe.updatePlayerCharpter(viewPoints: chapters, player: player)
          let markers = original.navigationMarkerGroups.first!.timedNavigationMarkers!
          assert(markers.count == 20 && manager.starts == 19 && manager.peak <= 3 && manager.active == 0)
          for (index, marker) in markers.enumerated() {
              let title = try! await marker.items.first!.load(.stringValue)
              assert(title == "Chapter \\(index)")
              assert(CMTimeGetSeconds(marker.timeRange.start) == Double(index * 10))
              assert(marker.items.count == 2)
          }
          let stale = item()
          player.replaceCurrentItem(with: stale)
          let replacement = Task { await probe.updatePlayerCharpter(viewPoints: chapters, player: player) }
          while manager.active == 0 { await Task.yield() }
          assert(stale.navigationMarkerGroups.first!.timedNavigationMarkers!.count == 20)
          player.replaceCurrentItem(with: item())
          await replacement.value
          assert(stale.navigationMarkerGroups.first!.timedNavigationMarkers![1].items.count == 1)
          let cancelled = player.currentItem!
          let task = Task { await probe.updatePlayerCharpter(viewPoints: chapters, player: player) }
          while manager.active == 0 { await Task.yield() }
          task.cancel()
          await task.value
          assert(cancelled.navigationMarkerGroups.first!.timedNavigationMarkers![1].items.count == 1 && manager.active == 0)
          let invalid = PlayerInfo.ViewPoint(type: 1, from: -1, to: 10, content: "Invalid", imgUrl: nil)
          await probe.updatePlayerCharpter(viewPoints: [chapters[2], invalid, chapters[0]], player: player)
          let ordered = cancelled.navigationMarkerGroups.first!.timedNavigationMarkers!
          assert(ordered.count == 2 && CMTimeGetSeconds(ordered[0].timeRange.start) == 0)
          await probe.updatePlayerCharpter(viewPoints: [], player: player)
          assert(cancelled.navigationMarkerGroups.isEmpty)
          player.replaceCurrentItem(with: nil)
          print("PASS: actual chapter pipeline writes native AVKit markers in order, reuses images, caps downloads at three and rejects stale/cancelled results")
          var online: VideoOnlineCountPlugin? = VideoOnlineCountPlugin(aid: 1, cid: 2)
          weak let released = online
          online!.playerWillStart(player: player)
          online!.playerWillStart(player: player)
          while WebRequest.active == 0 { await Task.yield() }
          assert(WebRequest.starts == 1)
          online!.playerWillCleanUp(playerVC: AVPlayerViewController())
          while WebRequest.active != 0 { await Task.yield() }
          online!.playerWillStart(player: player)
          while WebRequest.active == 0 { await Task.yield() }
          assert(WebRequest.starts == 2)
          online = nil
          while WebRequest.active != 0 { await Task.yield() }
          assert(released == nil)
          print("PASS: production online-count task starts once, cancels on cleanup/deinit and releases its plugin; request is a cancellable stub")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-chapters-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
    '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: native chapter compilation' unless status.success?
  if ARGV.include?('--simulator')
    simulator = ENV.fetch('ATV_SIMULATOR_ID') { abort 'Set ATV_SIMULATOR_ID to an explicit acceptance simulator UUID' }
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', simulator, binary)
    puts output
    abort 'FAIL: native chapter execution' unless status.success?
  end
end
puts 'PASS: production chapter pipeline compiles under Swift 6'
