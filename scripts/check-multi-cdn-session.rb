require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
plugin = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift")
common = File.read("#{root}/BilibiliLive/Component/Player/CommonPlayerViewController.swift")
protocol = File.read("#{root}/BilibiliLive/Component/Player/Plugins/CommonPlayerPlugin.swift")

def block(source, signature)
  start = source.index(signature) or abort "FAIL: missing #{signature}"
  opening = source.index('{', start)
  depth = 1
  ending = opening + 1
  while depth.positive?
    abort "FAIL: unterminated #{signature}" unless source[ending]
    depth += 1 if source[ending] == '{'
    depth -= 1 if source[ending] == '}'
    ending += 1
  end
  source[start...ending]
end

policy = block(plugin, 'struct VideoMediaSessionPolicy')
swift = <<~SWIFT
  import Foundation
  enum MediaTransportMode { case direct, proxy, accelerated }
  #{policy}
  var direct = VideoMediaSessionPolicy(accelerationEnabled: false)
  assert(direct.transportMode == .direct && !direct.beginDirectRecovery())
  assert(!direct.waitingExceeded(isWaiting: true, now: 100))
  assert(!direct.waitingExceeded(isWaiting: true, now: 1000))
  var accelerated = VideoMediaSessionPolicy(accelerationEnabled: true)
  assert(accelerated.transportMode == .accelerated)
  assert(!accelerated.waitingExceeded(isWaiting: true, now: 100))
  assert(!accelerated.waitingExceeded(isWaiting: true, now: 155))
  assert(accelerated.waitingExceeded(isWaiting: true, now: 160))
  assert(accelerated.beginDirectRecovery())
  assert(accelerated.transportMode == .direct && !accelerated.beginDirectRecovery())
  assert(!accelerated.waitingExceeded(isWaiting: true, now: 1000))
  var interrupted = VideoMediaSessionPolicy(accelerationEnabled: true)
  assert(!interrupted.waitingExceeded(isWaiting: true, now: 10))
  assert(!interrupted.waitingExceeded(isWaiting: false, now: 65))
  assert(!interrupted.waitingExceeded(isWaiting: true, now: 70))
  assert(!interrupted.waitingExceeded(isWaiting: true, now: 125))
  assert(interrupted.waitingExceeded(isWaiting: true, now: 130))
  interrupted.resetWaiting()
  assert(!interrupted.waitingExceeded(isWaiting: true, now: 500))
  assert(!interrupted.waitingExceeded(isWaiting: true, now: 555))
  print("PASS: session mode snapshot, one direct fallback, continuous 60s waiting and reset")
SWIFT
Dir.mktmpdir('atv-multi-cdn-session-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  abort output unless status.success?
  puts output
end

abort 'FAIL: setting must only be read at plugin initialization' unless plugin.scan('Settings.multiCDNEnabled').length == 1 && block(plugin, 'init(playInfo:').include?('Settings.multiCDNEnabled')
logging = block(plugin, 'private func logNetworkStatus()')
abort 'FAIL: watchdog must run without access logs on a monotonic clock' unless logging.index('checkWaitingRecovery') && logging.index('checkWaitingRecovery') < logging.index('accessLog()') && logging.include?('systemUptime')
abort 'FAIL: timer must start on installation' unless block(plugin, 'func prepare(toPlay').include?('startNetworkLogging()')
prepared = block(plugin, 'private func preparedMedia(')
abort 'FAIL: warm cache must match the session mode and still be active' unless prepared.include?('cached.delegate.effectiveTransportMode == transportMode') && prepared.include?('cached.delegate.isMediaTransportActive') && prepared.include?('!sessionPolicy.attemptedDirectRecovery')
abort 'FAIL: accelerated sessions must skip startup probes' unless prepared.include?('transportMode == .direct') && prepared.include?('transportMode: transportMode')
abort 'FAIL: runtime host switching must depend on actual playlist transport' unless block(plugin, 'private func checkStallHealth(').include?('playbackTransportMode == .direct')
recovery = block(plugin, 'func tryRecoverFromFailure(')
abort 'FAIL: recovery must consume its budget and cancel the old transport' unless recovery.include?('beginDirectRecovery()') && recovery.include?('cancelMediaTransport()')
load = block(plugin, 'private func loadMedia(')
abort 'FAIL: preparation errors must use the same direct budget' unless load.include?('beginDirectRecovery()') && load.include?('transportMode: .direct')
ready = block(plugin, 'func playerWillStart(')
abort 'FAIL: replacement ready must not seek back to original resume' if ready.include?('playData.playerStartPos')
abort 'FAIL: ready seek needs identity and generation guards before play' unless ready.scan('ensureActiveLoad').length >= 2 && ready.include?('playerVC.player === player') && ready.include?('player.currentItem === item') && ready.include?('state.shouldResume') && ready.include?('state.rate')
abort 'FAIL: teardown must invalidate async work and transport' unless block(plugin, 'private func invalidatePendingLoad(').include?('cancelMediaTransport()')
abort 'FAIL: unsafe deferred autoplay reset remains' if plugin.include?('commonVC?.autoPlayWhenReady = true') || plugin.include?('newPlayer.play()')
abort 'FAIL: failure interception missing' unless protocol.include?('func tryRecoverFromFailure(player: AVPlayer) -> Bool { false }') && common.index('tryRecoverFromFailure(player: player)') < common.index('self.activePlugins.forEach { $0.playerDidFail')
abort 'FAIL: feed stall recovery must wait for the accelerated watchdog' unless protocol.include?('func handlesPlaybackStall(player: AVPlayer) -> Bool { false }') && common.include?('handlesPlaybackStall(player: player)')
puts 'PASS: cache/probe isolation, preparation fallback, lifecycle/seek guards and failure ownership contracts'

# Run production restoration/recovery methods with only the AVKit boundary replaced.
state = block(plugin, 'private struct PlaybackState').sub('private struct', 'struct')
methods = ['func playerWillStart(', 'func playerDidStart(', 'func playerDidPause(',
           'private func playbackState(', 'private func ensureActiveLoad(', 'private func beginLoadGeneration(',
           'func tryRecoverFromFailure(', 'func handlesPlaybackStall(',
           'private func checkWaitingRecovery(', 'private func invalidatePendingLoad('].map do |signature|
  block(plugin, signature).sub('private func', 'func')
end.join("\n")
swift = <<~SWIFT
  import Foundation
  enum MediaTransportMode { case direct, proxy, accelerated }
  #{policy}
  struct CMTime {
      let seconds: Double
      init(seconds: Double, preferredTimescale: Int) { self.seconds = seconds }
      static let zero = CMTime(seconds: 0, preferredTimescale: 1)
  }
  @MainActor final class AVPlayerItem { enum Status { case readyToPlay, failed }; var status = Status.readyToPlay }
  @MainActor final class AVPlayer {
      enum Control { case paused, playing, waitingToPlayAtSpecifiedRate }
      var timeControlStatus = Control.paused, rate: Float = 0, defaultRate: Float = 1.75
      var currentItem: AVPlayerItem? = AVPlayerItem()
      var seconds = 0.0, plays = 0, seeks = 0
      var suspendSeek = false
      var seeking: CheckedContinuation<Bool, Never>?
      func currentTime() -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
      func seek(to: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) async -> Bool {
          seeks += 1
          let finished = suspendSeek ? await withCheckedContinuation { seeking = $0 } : true
          if finished { seconds = to.seconds }
          return finished
      }
      func completeSeek(_ finished: Bool) {
          let continuation = seeking!
          seeking = nil
          continuation.resume(returning: finished)
      }
      func playImmediately(atRate: Float) { plays += 1; rate = atRate; timeControlStatus = .playing }
      func pause() { rate = 0; timeControlStatus = .paused }
  }
  @MainActor final class AVPlayerViewController { var player: AVPlayer? }
  enum Settings { struct Speed { let value: Float }; static let mediaPlayerSpeed = Speed(value: 1.75) }
  enum Logger { static func warn(_ message: String) {} }
  struct VideoPlayURLInfo {}
  struct Detail { var playerStartPos: Int? = 120; let videoPlayURLInfo = VideoPlayURLInfo(); let playerInfo: Int? = nil }
  @MainActor final class Delegate {
      var playbackTransportMode = MediaTransportMode.accelerated, cancellations = 0
      func cancelMediaTransport() { cancellations += 1 }
  }
  @MainActor final class Probe {
      #{state}
      var playerVC: AVPlayerViewController? = AVPlayerViewController()
      var loadGeneration = 1, lastMaxQuality: Int? = 120, lastStreamIndex: Int? = 2
      var loadTask: Task<Void, Never>?, startTask: Task<Void, Never>?
      var waitingObservation: Int?
      var sessionPolicy = VideoMediaSessionPolicy(accelerationEnabled: true)
      var playerDelegate: Delegate? = Delegate()
      weak var recoveringPlayer: AVPlayer?
      var playbackWasRequested = true, hasInstalledPlayer = false
      var playData = Detail(), requests = 0
      var onRestoreSeekFailure: ((@escaping () -> Bool) -> Void)?
      var pendingStart: (player: AVPlayer, item: AVPlayerItem, generation: Int, state: PlaybackState)?
      func stopNetworkLogging() {}
      func startLoad(urlInfo: VideoPlayURLInfo, playerInfo: Int?, maxQuality: Int?, streamIndex: Int?, isQualitySwitch: Bool) {
          assert(maxQuality == 120 && streamIndex == 2 && isQualitySwitch)
          requests += 1
      }
      #{methods}
  }
  @main struct Check {
      @MainActor static func main() async {
          let host = Probe(), old = AVPlayer()
          host.playerVC!.player = old
          old.seconds = 480; old.timeControlStatus = .playing; old.rate = 1.75
          let playing = host.playbackState(from: old)
          assert(playing.position == 480 && playing.shouldResume && playing.rate == 1.75)
          old.pause(); host.playerDidPause(player: old); old.currentItem!.status = .failed
          let pausedFailure = host.playbackState(from: old)
          assert(pausedFailure.position == 480 && !pausedFailure.shouldResume)
          let delegate = host.playerDelegate!
          assert(host.tryRecoverFromFailure(player: old))
          assert(host.requests == 1 && delegate.cancellations == 1)
          assert(host.tryRecoverFromFailure(player: old) && host.requests == 1)
          assert(host.handlesPlaybackStall(player: old))
          host.recoveringPlayer = nil; delegate.playbackTransportMode = .direct
          assert(!host.tryRecoverFromFailure(player: old))
          assert(!host.handlesPlaybackStall(player: old))

          let failing = Probe(), failed = AVPlayer()
          failing.playerVC!.player = failed
          failed.currentItem!.status = .failed
          failing.playerDidPause(player: failed)
          assert(failing.playbackState(from: failed).shouldResume)
          assert(failing.tryRecoverFromFailure(player: failed), "failed players may report paused; still recover")
          let watched = Probe(), waiting = AVPlayer()
          watched.playerVC!.player = waiting; waiting.timeControlStatus = .waitingToPlayAtSpecifiedRate
          assert(!watched.checkWaitingRecovery(player: waiting, now: 10))
          assert(!watched.checkWaitingRecovery(player: waiting, now: 65))
          assert(watched.checkWaitingRecovery(player: waiting, now: 70) && watched.requests == 1)
          print("PASS: failed+paused recovery, real pause intent, preserved quality/stream and one owner before Feed")

          for (supersede, finished) in [(false, true), (true, true), (false, false), (true, false)] {
              let probe = Probe(), player = AVPlayer()
              probe.onRestoreSeekFailure = { _ in assertionFailure("stale seek reported visible recovery") }
              probe.playerVC!.player = player
              probe.pendingStart = (player, player.currentItem!, 1,
                                    .init(position: 480, shouldResume: true, rate: 1.75))
              assert(probe.playbackState(from: player).position == 480)
              player.suspendSeek = true
              probe.playerWillStart(player: player)
              while player.seeking == nil { await Task.yield() }
              let task = probe.startTask!
              assert(probe.pendingStart?.state.position == 480)
              let replacement = AVPlayer()
              if supersede {
                  let generation = probe.beginLoadGeneration()
                  probe.playerVC!.player = replacement
                  probe.pendingStart = (replacement, replacement.currentItem!, generation,
                                        .init(position: 600, shouldResume: true, rate: 1.75))
                  replacement.suspendSeek = true
                  probe.playerWillStart(player: replacement)
                  while replacement.seeking == nil { await Task.yield() }
              } else {
                  probe.invalidatePendingLoad(tearingDown: true)
              }
              player.completeSeek(finished)
              await task.value
              assert(player.plays == 0 && player.seeks == 1, "stale seek completion restarted playback or retried")
              if supersede {
                  assert(probe.pendingStart?.player === replacement && probe.startTask != nil,
                         "stale seek cleared the new restoration")
                  replacement.completeSeek(true)
                  await probe.startTask?.value
                  assert(replacement.seconds == 600 && replacement.plays == 1)
              }
          }
          for shouldResume in [false, true] {
              let probe = Probe(), player = AVPlayer()
              probe.playerVC!.player = player
              probe.playbackWasRequested = shouldResume
              probe.pendingStart = (player, player.currentItem!, 1,
                                    .init(position: 480, shouldResume: shouldResume, rate: 1.75))
              probe.playerWillStart(player: player)
              await probe.startTask!.value
              assert(player.seconds == 480 && player.plays == (shouldResume ? 1 : 0))
              assert(player.defaultRate == 1.75 && probe.pendingStart == nil)
          }
          print("PASS: replacement position/rate/pause; cancelled and superseded seeks cannot restart playback")

          let interruptedRestore = Probe(), interruptedPlayer = AVPlayer()
          var isCurrentFailure: (() -> Bool)?
          var failureCount = 0
          interruptedRestore.onRestoreSeekFailure = {
              failureCount += 1
              isCurrentFailure = $0
          }
          interruptedRestore.playerVC!.player = interruptedPlayer
          interruptedRestore.pendingStart = (interruptedPlayer, interruptedPlayer.currentItem!, 1,
                                             .init(position: 480, shouldResume: true, rate: 1.75))
          interruptedPlayer.suspendSeek = true
          interruptedRestore.playerWillStart(player: interruptedPlayer)
          while interruptedPlayer.seeking == nil { await Task.yield() }
          let interruptedTask = interruptedRestore.startTask!
          interruptedRestore.playerWillStart(player: interruptedPlayer)
          interruptedPlayer.seconds = 275 // A native scrub can interrupt a restore seek.
          interruptedPlayer.completeSeek(false)
          await interruptedTask.value
          assert(interruptedPlayer.plays == 0, "unfinished seek started playback at the wrong position")
          assert(interruptedPlayer.seeks == 1 && interruptedPlayer.seconds == 275,
                 "interrupted restore must not seek over the newer position")
          assert(interruptedRestore.pendingStart == nil && interruptedRestore.startTask == nil,
                 "unfinished seek left restoration pending")
          assert(failureCount == 1 && isCurrentFailure?() == true,
                 "the current failed seek must signal visible recovery exactly once")
          let recovered = interruptedRestore.playbackState(from: interruptedPlayer)
          assert(recovered.position == 275 && !recovered.shouldResume)
          let replacement = AVPlayer()
          interruptedRestore.loadGeneration += 1
          assert(isCurrentFailure?() == false, "a deferred failure cannot affect a newer request")
          interruptedRestore.playerVC!.player = replacement
          interruptedRestore.pendingStart = (replacement, replacement.currentItem!, 2, recovered)
          interruptedRestore.playerWillStart(player: replacement)
          await interruptedRestore.startTask!.value
          assert(replacement.seconds == 275 && replacement.plays == 0 && interruptedRestore.pendingStart == nil)
          print("PASS: unfinished restore ends without autoplay or reseeking, and a later request restores successfully")

          for receivesRateCallback in [false, true] {
              let probe = Probe(), player = AVPlayer()
              probe.playerVC!.player = player
              probe.pendingStart = (player, player.currentItem!, 1,
                                    .init(position: 480, shouldResume: true, rate: 1.75))
              var recovery: (() -> Bool)?
              probe.onRestoreSeekFailure = { recovery = $0 }
              player.suspendSeek = true
              probe.playerWillStart(player: player)
              while player.seeking == nil { await Task.yield() }
              let task = probe.startTask!
              player.timeControlStatus = .waitingToPlayAtSpecifiedRate
              player.rate = 1.25
              if receivesRateCallback { probe.playerDidStart(player: player) }
              player.seconds = 275
              player.completeSeek(false)
              await task.value
              assert(recovery?() == true, "waiting must still deliver current seek failure to loading UI")
              assert(player.plays == 0 && player.seeks == 1 && player.seconds == 275 && player.rate == 1.25 &&
                     player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                     "UI recovery must not start, pause or replace a newer scrub")
              assert(probe.pendingStart == nil && probe.startTask == nil)
              player.timeControlStatus = .playing
              assert(recovery?() == false, "actual playback must supersede deferred recovery")
              player.timeControlStatus = .waitingToPlayAtSpecifiedRate
              player.currentItem = AVPlayerItem()
              assert(recovery?() == false, "a replacement item cannot receive a previous seek error")
          }
          print("PASS: waiting seek failure reaches UI even after a positive-rate callback, preserving native intent")

          let resumed = Probe(), resumingPlayer = AVPlayer()
          resumed.playerVC!.player = resumingPlayer
          resumed.playbackWasRequested = false
          resumed.pendingStart = (resumingPlayer, resumingPlayer.currentItem!, 1,
                                  .init(position: 480, shouldResume: false, rate: 1.75))
          resumingPlayer.suspendSeek = true
          resumed.playerWillStart(player: resumingPlayer)
          while resumingPlayer.seeking == nil { await Task.yield() }
          let resumeTask = resumed.startTask!
          resumingPlayer.timeControlStatus = .waitingToPlayAtSpecifiedRate
          resumingPlayer.completeSeek(true)
          await resumeTask.value
          assert(resumed.playbackState(from: resumingPlayer).shouldResume && resumingPlayer.plays == 0,
                 "a successful restore must remember, not resend, a newer waiting play request")

          let broken = Probe(), acceleratedPlayer = AVPlayer()
          var directFailureCount = 0
          broken.onRestoreSeekFailure = { isCurrent in
              assert(isCurrent())
              directFailureCount += 1
          }
          broken.playerVC!.player = acceleratedPlayer
          broken.pendingStart = (acceleratedPlayer, acceleratedPlayer.currentItem!, 1,
                                 .init(position: 480, shouldResume: true, rate: 1.75))
          acceleratedPlayer.suspendSeek = true
          broken.playerWillStart(player: acceleratedPlayer)
          while acceleratedPlayer.seeking == nil { await Task.yield() }
          let acceleratedTask = broken.startTask!
          acceleratedPlayer.currentItem!.status = .failed
          acceleratedPlayer.completeSeek(false)
          await acceleratedTask.value
          assert(acceleratedPlayer.plays == 0 && broken.requests == 1 && directFailureCount == 0)
          assert(broken.tryRecoverFromFailure(player: acceleratedPlayer) && broken.requests == 1)
          let fallbackState = broken.playbackState(from: acceleratedPlayer)
          assert(fallbackState.position == 480 && fallbackState.shouldResume)
          let directPlayer = AVPlayer()
          let directGeneration = broken.beginLoadGeneration()
          broken.playerVC!.player = directPlayer
          broken.pendingStart = (directPlayer, directPlayer.currentItem!, directGeneration, fallbackState)
          broken.playerWillStart(player: directPlayer)
          await broken.startTask!.value
          assert(directPlayer.seconds == 480 && directPlayer.plays == 1 && broken.pendingStart == nil)
          let failedDirect = AVPlayer()
          broken.playerDelegate!.playbackTransportMode = .direct
          let failedGeneration = broken.beginLoadGeneration()
          broken.playerVC!.player = failedDirect
          broken.pendingStart = (failedDirect, failedDirect.currentItem!, failedGeneration, fallbackState)
          failedDirect.suspendSeek = true
          broken.playerWillStart(player: failedDirect)
          while failedDirect.seeking == nil { await Task.yield() }
          let failedTask = broken.startTask!
          failedDirect.currentItem!.status = .failed
          failedDirect.completeSeek(false)
          await failedTask.value
          assert(failedDirect.plays == 0 && broken.requests == 1 && directFailureCount == 1)
          print("PASS: actual item failure consumes the direct fallback once and retains the intended position")

          for userPlays in [false, true] {
              let probe = Probe(), player = AVPlayer()
              probe.playerVC!.player = player
              probe.playbackWasRequested = !userPlays
              probe.pendingStart = (player, player.currentItem!, 1,
                                    .init(position: 480, shouldResume: !userPlays, rate: 1.75))
              player.suspendSeek = true
              probe.playerWillStart(player: player)
              while player.seeking == nil { await Task.yield() }
              let task = probe.startTask!
              if userPlays {
                  player.playImmediately(atRate: 1.25)
                  probe.playerDidStart(player: player)
              } else {
                  player.pause()
                  probe.playerDidPause(player: player)
              }
              player.completeSeek(true)
              await task.value
              assert(player.rate == (userPlays ? 1.25 : 0) && player.plays == (userPlays ? 1 : 0),
                     "seek completion overwrote newer playback intent")
              assert(probe.pendingStart == nil && probe.startTask == nil)
          }
          print("PASS: late seek completion preserves newer play and pause intent")
      }
  }
SWIFT
Dir.mktmpdir('atv-session-lifecycle-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  abort output unless status.success?
  puts output
end
