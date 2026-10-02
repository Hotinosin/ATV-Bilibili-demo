require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/MaskProvider/BMaskProvider.swift")
header = source[/    struct WebMaskInfoHeader \{.*?\n    }/m]
error = source[/    fileprivate enum MaskDecodeError: Error \{.*?\}/]
abort 'FAIL: mask header source missing' unless header && error
swift = <<~SWIFT
  import Foundation
  enum Probe {
      #{error}
      #{header}
      static func check() throws {
          for count in 0..<16 {
              do { _ = try WebMaskInfoHeader.decode(data: Data(repeating: 0, count: count)); assertionFailure("Truncated header accepted") }
              catch MaskDecodeError.invalidData { }
          }
          let bytes: [UInt8] = [1, 2, 3, 4, 0, 0, 0, 2, 7, 0, 0, 0, 0, 0, 1, 0]
          let header = try WebMaskInfoHeader.decode(data: Data(bytes))
          assert(header.tag == 1 && header.tag3 == 4 && header.version == 2)
          assert(header.checkcode == 7 && header.segments == 256)
      }
  }
  try Probe.check()
  print("PASS: actual mask header rejects truncation and decodes big-endian fields")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: mask header regression' unless status.success?
