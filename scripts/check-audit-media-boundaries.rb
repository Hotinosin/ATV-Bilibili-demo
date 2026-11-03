require 'open3'
require 'base64'
require 'zlib'

root = File.expand_path('..', __dir__)
mask = File.read("#{root}/BilibiliLive/Component/Video/MaskProvider/BMaskProvider.swift")
limits = mask[/private enum MaskResourceLimits \{.*?\n\}/m] or abort 'Missing bounded decoder'
limits = limits.gsub('BMaskProvider.MaskDecodeError', 'ProbeError')
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
resolution = loader[/    private static func validVideoResolution.*?\n    }/m] or abort 'Missing resolution validation'
def gzip(value)
  compressor = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, Zlib::MAX_WBITS + 16)
  compressor.deflate(value, Zlib::FINISH)
ensure
  compressor&.close
end
normal = Base64.strict_encode64(gzip('valid mask segment'))
zlib_normal = Base64.strict_encode64(Zlib::Deflate.deflate('valid mask segment'))
bomb = Base64.strict_encode64(gzip('x' * (16 * 1024 * 1024 + 1)))
swift = <<~SWIFT
  import Foundation
  import zlib
  enum ProbeError: Error { case invalidData }
  #{limits}
  enum Resolution {
      #{resolution.sub('private static', 'static')}
  }
  let normal = Data(base64Encoded: "#{normal}")!
  let wrapped = Data(base64Encoded: "#{zlib_normal}")!
  let decodedWrapped = try MaskResourceLimits.inflateSegment(wrapped)
  assert(decodedWrapped == Data("valid mask segment".utf8))
  let bomb = Data(base64Encoded: "#{bomb}")!
  assert(try MaskResourceLimits.inflateSegment(normal) == Data("valid mask segment".utf8))
  do { _ = try MaskResourceLimits.inflateSegment(bomb); fatalError("Compression bomb accepted") }
  catch ProbeError.invalidData { }
  do { _ = try MaskResourceLimits.inflateSegment(normal.dropLast()); fatalError("Truncated gzip accepted") }
  catch ProbeError.invalidData { }
  for width: Int? in [nil, 0, -1] {
      assert(Resolution.validVideoResolution(width: width, height: 1080) == nil)
      assert(Resolution.validVideoResolution(width: 1920, height: width) == nil)
  }
  assert(Resolution.validVideoResolution(width: 3840, height: 2160) == "3840x2160")
  print("PASS: production bounded inflate accepts normal data, rejects oversized/truncated gzip; optional/zero/negative dimensions are safe")
SWIFT
swift.sub!('assert(try MaskResourceLimits.inflateSegment(normal) == Data("valid mask segment".utf8))', 'let decoded = try MaskResourceLimits.inflateSegment(normal); assert(decoded == Data("valid mask segment".utf8))')
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: media boundaries' unless status.success?
