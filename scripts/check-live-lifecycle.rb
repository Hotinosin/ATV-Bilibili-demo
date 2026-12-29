# ## [2026-12-30]
# - Check that ending live playback also cancels the history request.
require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Module/Live/LivePlayerViewModel.swift', __dir__))
controller = File.read(File.expand_path('../BilibiliLive/Module/Live/LivePlayerViewController.swift', __dir__))
stop = source[/    func stop\(\).*?\n    \}/m] or abort 'Missing live stop'
abort 'Live disappearance must use the common exit decision' if controller.include?('override func viewWillDisappear') || controller.include?('override func viewDidDisappear')
abort 'Missing unified live stop entry' unless controller.match?(/override func stopPlayback\(\) \{\s*viewModel\?\.stop\(\)\s*super\.stopPlayback\(\)/)
abort 'Unowned live work' unless source.include?('loadTask = Task { [weak self]') && source.include?('retryTask = Task { [weak self]')
abort 'Missing cancelled completion guard' unless source.scan('guard !Task.isCancelled, !stopped else { return }').length == 2
swift = <<~SWIFT
  import Foundation
  @MainActor final class Provider {
      var stops = 0
      func stop() { stops += 1 }
  }
  @MainActor final class Probe {
      var stopped = false
      var loadTask: Task<Void, Never>?
      var retryTask: Task<Void, Never>?
      var historyTask: Task<Void, Never>?
      var historyAccount: Int?
      var broadcastStart: Int64?
      var history = (entries: [1], unused: false)
      var roomID = 1
      var danMuProvider: Provider? = Provider()
      var onPluginReady: (() -> Void)? = {}
      var onError: (() -> Void)? = {}
      #{stop}
  }
  actor LiveDanmuHistoryCache {
      static let shared = LiveDanmuHistoryCache()
      func save(_ entries: [Int], account: Int, room: Int, start: Int64) {}
  }
  struct Check {
      @MainActor static func main() async {
          let probe = Probe()
          let load = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
          let retry = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
          let history = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
          probe.loadTask = load
          probe.retryTask = retry
          probe.historyTask = history
          probe.stop()
          assert(load.isCancelled && retry.isCancelled && history.isCancelled && probe.historyTask == nil)
          assert(probe.stopped && probe.loadTask == nil && probe.retryTask == nil)
          assert(probe.onPluginReady == nil && probe.onError == nil)
          assert(probe.danMuProvider?.stops == 1)
          await load.value
          await retry.value
          await history.value
          probe.stop()
          assert(probe.danMuProvider?.stops == 1, "repeated stop/deinit must not disconnect twice")
          print("PASS: actual live stop cancels load/retry, disconnects provider and removes callbacks")
      }
  }
  Task { await Check.main(); exit(0) }
  dispatchMain()
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: live lifecycle' unless status.success?
