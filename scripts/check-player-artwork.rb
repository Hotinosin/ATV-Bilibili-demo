require 'open3'
require 'tmpdir'

source = File.read(File.expand_path('../BilibiliLive/Component/Player/AVPlayerMetaUtils.swift', __dir__))
method = source[/    nonisolated static func makeArtwork\(.*?\n    \}/m] or abort 'FAIL: nonisolated artwork boundary missing'
swift = <<~SWIFT
  import UIKit
  import MediaPlayer
  enum Probe {
  #{method}
  }
  @main struct Check {
      static func main() async {
          await Task.detached {
              let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 9)).image { _ in }
              let artwork = Probe.makeArtwork(image: image)
              let requested = artwork.image(at: CGSize(width: 16, height: 9))
              assert(requested?.size == image.size)
          }.value
          print("PASS: production artwork callback executes on a background executor under Swift 6")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-artwork-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: artwork compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: background artwork callback' unless status.success?
  end
end
puts 'PASS: player artwork boundary compiles under Swift 6'
