require 'open3'

root = File.expand_path('..', __dir__)
plugin = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoClipsPlugin.swift").sub('import AVKit', '')
model = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/    struct ClipInfo:.*?\n    }\n/m]
abort 'FAIL: immutable clip model missing' unless model
sponsor = File.read("#{root}/BilibiliLive/Component/Player/Plugins/SponsorSkipPlugin.swift").sub('import AVKit', '')
sponsor_model = File.read("#{root}/BilibiliLive/Request/SponsorBlockRequest.swift")[/    struct SkipSegment:.*?\n    }/m]
abort 'FAIL: immutable sponsor model missing' unless sponsor_model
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
      struct Identifier { let rawValue: String; init(_ rawValue: String) { self.rawValue = rawValue } }
      let title: String
      let identifier: Identifier
      let handler: (UIAction) -> Void
      init(title: String, identifier: Identifier = Identifier(""), handler: @escaping (UIAction) -> Void) {
          self.title = title; self.identifier = identifier; self.handler = handler
      }
      func perform() { handler(self) }
  }
  @MainActor final class AVPlayerViewController {
      var contextualActions: [UIAction] = []
      var player: AVPlayer?
  }
  @MainActor enum Settings {
      enum SponsorMode { case jump, tip }
      static var autoSkip = true
      static var enableSponsorBlock = SponsorMode.jump
  }
  enum Logger { static func debug(_ value: String) {} }
  enum SponsorBlockRequest {
      #{sponsor_model}
      @MainActor static var delayed = false
      @MainActor static func getSkipSegments(bvid: String) async throws -> [SkipSegment] {
          if delayed { try await Task.sleep(nanoseconds: 10_000_000_000) }
          return [SkipSegment(segment: [10, 20], category: "sponsor", UUID: "one", actionType: "skip", videoDuration: 100)]
      }
  }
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
  #{sponsor}
  extension SponsorSkipPlugin { var clipCountForCheck: Int { clipInfos.count } }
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
  let sponsorPlayer = AVPlayer()
  let sponsorController = AVPlayerViewController()
  let sponsorPlugin = SponsorSkipPlugin(bvid: "video", duration: 100)
  sponsorPlugin.playerDidLoad(playerVC: sponsorController)
  while sponsorPlugin.clipCountForCheck == 0 { await Task.yield() }
  sponsorPlugin.playerWillStart(player: sponsorPlayer)
  assert(sponsorPlayer.observers.count == 2)
  sponsorPlayer.fireStart()
  sponsorPlayer.fireEnd()
  assert(sponsorPlayer.seeks == 1)
  sponsorPlayer.fireStart()
  sponsorController.contextualActions[0].perform()
  sponsorPlayer.fireEnd()
  assert(sponsorPlayer.seeks == 1)
  Settings.enableSponsorBlock = .tip
  sponsorPlugin.playerWillStart(player: sponsorPlayer)
  assert(sponsorPlayer.observers.count == 2)
  sponsorPlayer.fireStart()
  sponsorController.contextualActions[0].perform()
  assert(sponsorPlayer.seeks == 2)
  sponsorPlugin.playerDidCleanUp(player: sponsorPlayer)
  sponsorPlugin.playerWillCleanUp(playerVC: sponsorController)
  assert(sponsorPlayer.observers.isEmpty)
  SponsorBlockRequest.delayed = true
  let cancelledPlugin = SponsorSkipPlugin(bvid: "cancelled", duration: 100)
  cancelledPlugin.playerDidLoad(playerVC: sponsorController)
  await Task.yield()
  cancelledPlugin.playerWillCleanUp(playerVC: sponsorController)
  await Task.yield()
  assert(cancelledPlugin.clipCountForCheck == 0)
  print("PASS: actual Swift 6 clip plugin, per-player skip state, manual action and observer cleanup")
  print("PASS: actual Swift 6 sponsor plugin, auto/manual skip, cancel action and teardown cancellation")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: clip concurrency regression' unless status.success?
