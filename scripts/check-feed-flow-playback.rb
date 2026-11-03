require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
browser = File.read("#{root}/BilibiliLive/Module/ViewController/FeedFlowBrowserViewController.swift")
player = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewController.swift")
screen = File.read("#{root}/BilibiliLive/Module/ViewController/FeedFlowScreen.swift")
ended = player[/    override func playerDidEnd\(player: AVPlayer\) \{.*?\n    }/m]&.sub('override ', '')
callback = browser[/        controller.onPlaybackEnded = \{.*?\n        }/m]
progress = browser[/    private func updatePreviewProgress\(player: AVPlayer\) \{.*?\n    }/m]&.sub('private ', '')
abort 'FAIL: missing production callbacks' unless ended && callback && progress
cleanup = browser[/    private func removePreviewController\(\) \{.*?\n    }/m]
abort 'FAIL: preview teardown must clear observer and end callback' unless cleanup.include?('removeTimeObserver') && cleanup.include?('progressObserver = nil') && cleanup.include?('onPlaybackEnded = nil') && cleanup.include?('playbackProgress = 0')
abort 'FAIL: bottom progress must be thin and noninteractive' unless screen.include?('.frame(height: 3)') && screen.include?('geometry.size.width * state.playbackProgress') && screen.include?('if !state.showsCover')
abort 'FAIL: automatic advance must reuse bounded pagination and reject stale generation' unless browser.include?('loadGeneration == generation, displayState.selectedIdentity == identity, items.indices.contains(target)')
swift = <<~SWIFT
  import Foundation
  enum Mode { case preview, regular }
  struct Time { let seconds: Double }
  final class Item { var duration = Time(seconds: 100) }
  final class AVPlayer {
      var elapsed = 25.0
      var currentItem: Item? = Item()
      func currentTime() -> Time { Time(seconds: elapsed) }
  }
  @MainActor final class VideoPlayerViewController {
      var playMode = Mode.preview
      var isStopping = false
      var onPlaybackEnded: (() -> Void)?
      #{ended}
  }
  @MainActor final class State { var playbackProgress = 0.0 }
  @MainActor final class Harness {
      var previewController: VideoPlayerViewController?
      let displayState = State()
      var steps: [Int] = []
      func stepPreview(direction: Int) { steps.append(direction) }
      func install(_ controller: VideoPlayerViewController) {
          previewController = controller
  #{callback}
      }
      #{progress}
  }
  @main struct Check {
      @MainActor static func main() {
          let harness = Harness()
          let controller = VideoPlayerViewController()
          let player = AVPlayer()
          harness.install(controller)
          assert(harness.steps.isEmpty, "installation does not advance")
          controller.playerDidEnd(player: player)
          assert(harness.steps == [1], "natural end advances once")
          controller.isStopping = true
          controller.playerDidEnd(player: player)
          controller.isStopping = false
          controller.playMode = .regular
          controller.playerDidEnd(player: player)
          assert(harness.steps == [1], "stopping and non-preview playback do not advance")
          controller.playMode = .preview
          harness.install(VideoPlayerViewController())
          controller.playerDidEnd(player: player)
          assert(harness.steps == [1], "stale player cannot advance replacement")
          for (elapsed, duration, expected) in [(25.0, 100.0, 0.25), (-2, 100, 0), (200, 100, 1), (20, 0, 0), (.nan, 100, 0), (20, .infinity, 0)] {
              player.elapsed = elapsed
              player.currentItem?.duration = Time(seconds: duration)
              harness.updatePreviewProgress(player: player)
              assert(harness.displayState.playbackProgress == expected)
          }
          player.currentItem = nil
          harness.updatePreviewProgress(player: player)
          assert(harness.displayState.playbackProgress == 0)
          print("PASS: production preview end routing, stale/stopped guards, finite bounded progress and teardown contracts")
      }
  }
SWIFT
Dir.mktmpdir('atv-feed-playback-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: immersive preview playback' unless status.success?
end
