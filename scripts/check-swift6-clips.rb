require 'open3'

root = File.expand_path('..', __dir__)
plugin = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoClipsPlugin.swift").sub('import AVKit', '')
model = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/    struct ClipInfo:.*?\n    }\n/m]
abort 'FAIL: immutable clip model missing' unless model
swift = <<~SWIFT
  import Foundation
  @MainActor protocol CommonPlayerPlugin {}
  enum VideoPlayURLInfo { #{model} }
  struct CMTime: Sendable {
      let seconds: Double
      init(seconds: Double, preferredTimescale: Int32) { self.seconds = seconds }
      static let zero = CMTime(seconds: 0, preferredTimescale: 1)
  }
  struct NSValue { let time: CMTime }
  @MainActor final class UIAction {
      let title: String
      let handler: (UIAction) -> Void
      init(title: String, handler: @escaping (UIAction) -> Void) { self.title = title; self.handler = handler }
      func perform() { handler(self) }
  }
  @MainActor final class AVPlayerViewController { var contextualActions: [UIAction] = [] }
  @MainActor enum Settings { static var autoSkip = true }
  @MainActor final class AVPlayer {
      var observers: [Int: @Sendable () -> Void] = [:]
      var nextID = 0
      var seeks = 0
      func addBoundaryTimeObserver(forTimes: [NSValue], queue: DispatchQueue, using callback: @escaping @Sendable () -> Void) -> Any {
          nextID += 1; observers[nextID] = callback; return nextID
      }
      func removeTimeObserver(_ token: Any) { observers[token as! Int] = nil }
      func seek(to: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) { seeks += 1 }
      func fireStart() { observers[observers.keys.min()!]!() }
      func fireEnd() { observers[observers.keys.max()!]!() }
  }
  #{plugin}
  let clips = [VideoPlayURLInfo.ClipInfo(start: 1, end: 10, clipType: "CLIP_TYPE_OP", toastText: nil)]
  let player = AVPlayer()
  let controller = AVPlayerViewController()
  let plugin = BVideoClipsPlugin(clipInfos: clips)
  plugin.playerDidLoad(playerVC: controller)
  plugin.playerWillStart(player: player)
  player.fireStart()
  assert(player.seeks == 1)
  player.fireStart()
  assert(player.seeks == 1 && controller.contextualActions.count == 1)
  controller.contextualActions[0].perform()
  assert(player.seeks == 2)
  player.fireEnd()
  assert(controller.contextualActions.isEmpty)
  plugin.playerWillStart(player: player)
  assert(player.observers.count == 2)
  let second = BVideoClipsPlugin(clipInfos: clips)
  let secondPlayer = AVPlayer()
  second.playerWillStart(player: secondPlayer)
  secondPlayer.fireStart()
  assert(secondPlayer.seeks == 1)
  plugin.playerDidCleanUp(player: player)
  assert(player.observers.isEmpty)
  print("PASS: actual Swift 6 clip plugin, per-player skip state, manual action and observer cleanup")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: clip concurrency regression' unless status.success?
