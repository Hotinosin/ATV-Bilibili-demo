require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/Live/LiveDanMuProvider.swift")
header = source[/private struct LiveWSHeader \{.*?\n\}/m]
operator = source[/private enum OperatorType: UInt32 \{.*?\n\}/m]
abort 'FAIL: live header source missing' unless header && operator
swift = <<~SWIFT
  import Foundation
  #{header}
  #{operator}
  for count in 0..<16 {
      assert(LiveWSHeader.decode(data: Data(repeating: 0, count: count)) == nil)
  }
  let packet = LiveWSHeader.encode(operatorType: .heartBeat, data: Data([1, 2, 3]))
  private let header = LiveWSHeader.decode(data: packet)!
  assert(header.size == 19 && header.headerSize == 16 && header.operatorType == 2)
  assert(LiveWSHeader.decode(data: Data(packet.dropLast())) == nil)
  var invalid = packet
  invalid[4] = 0
  invalid[5] = 1
  assert(LiveWSHeader.decode(data: invalid) == nil)
  print("PASS: actual live header validates bounds and round trips")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: live header regression' unless status.success?
