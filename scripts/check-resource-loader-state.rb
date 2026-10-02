require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift', __dir__))
abort 'FAIL: configuration must be private' unless source.include?('private func setBilibili(')
abort 'FAIL: playlist index validation missing' unless source.include?('guard playlists.indices.contains(index)') && source.include?('guard videoInfo.indices.contains(index)')
storage = source[/    private let subtitles = Mutex<\[String: String\]>\(\[:\]\)/]
host = source[/    private let segmentHost = Mutex<String\?>\(nil\)/]
getter = source.lines.find { |line| line.include?('var currentSegmentHost: String?') }
abort 'FAIL: synchronized state missing' unless storage && host && getter
swift = <<~SWIFT
  import Foundation
  import Synchronization
  final class Probe: Sendable {
      #{storage}
      #{host}
      #{getter}
      func update(_ index: Int) {
          subtitles.withLock { $0[String(index)] = "WEBVTT" }
          segmentHost.withLock { $0 = "cdn.example" }
      }
      var count: Int { subtitles.withLock { $0.count } }
  }
  let probe = Probe()
  DispatchQueue.concurrentPerform(iterations: 10000) { probe.update($0) }
  assert(probe.count == 10000)
  assert(probe.currentSegmentHost == "cdn.example")
  print("PASS: resource-loader cache/diagnostic state is synchronized; configuration and index guards remain enforced")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: resource loader state regression' unless status.success?
