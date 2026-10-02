require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Module/DLNA/NVASocket.swift', __dir__))
storage = source[/    private let currentVersion = Mutex<UInt32>\(1\)/]
method = source[/    private func nextVersion\(\) -> UInt32 \{.*?\n    \}/m]
abort 'FAIL: sequence implementation missing' unless storage && method
swift = <<~SWIFT
  import Foundation
  import Synchronization
  final class Probe: Sendable {
      #{storage}
      #{method.sub('private func', 'func')}
      func set(_ value: UInt32) { currentVersion.withLock { $0 = value } }
  }
  let probe = Probe()
  let results = Mutex<[UInt32]>([])
  DispatchQueue.concurrentPerform(iterations: 10000) { _ in
      let value = probe.nextVersion()
      results.withLock { $0.append(value) }
  }
  results.withLock { assert(Set($0) == Set(UInt32(2)...UInt32(10001))) }
  probe.set(UInt32.max)
  assert(probe.nextVersion() == 0)
  print("PASS: actual NVA sequence updates are atomic and wrap without trapping")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: NVA sequence regression' unless status.success?
