require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift")
policy = source[/    private func shouldLogNetworkStatus\(.*?\n    }/m]
abort 'FAIL: playback logging policy missing' unless policy
swift = <<~SWIFT
  import Foundation
  final class LogProbe {
      var lastNetworkLogAt: TimeInterval?
      #{policy.sub('private func', 'func')}
  }
  let log = LogProbe()
  var routineLogs = 0
  for tick in stride(from: 100.0, to: 160.0, by: 5) {
      if log.shouldLogNetworkStatus(now: tick, hasAnomaly: false) { routineLogs += 1 }
  }
  #if DEBUG
      precondition(routineLogs == 12)
      precondition(log.shouldLogNetworkStatus(now: 165, hasAnomaly: true))
  #else
      precondition(routineLogs == 1)
      precondition(log.shouldLogNetworkStatus(now: 160, hasAnomaly: false))
      precondition(log.shouldLogNetworkStatus(now: 165, hasAnomaly: true))
      precondition(!log.shouldLogNetworkStatus(now: 170, hasAnomaly: false))
      log.lastNetworkLogAt = nil
      precondition(log.shouldLogNetworkStatus(now: 171, hasAnomaly: false))
  #endif
  print("PASS: routine log rate, anomalies and lifecycle reset")
SWIFT
[[], ['-D', 'DEBUG']].each do |flags|
  output, status = Open3.capture2e('swift', *flags, '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
  puts output
  abort 'FAIL: playback logging regression' unless status.success?
end
