require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
sources = %w[Component/Player/Plugins/CommonPlayerPlugin.swift Component/Video/MaskProvider/MaskProvider.swift Component/Player/Plugins/MaskViewPugin.swift].map { |path| File.read("#{root}/BilibiliLive/#{path}") }.join("\n")
swift = <<~SWIFT
  import Combine
  @MainActor final class Defaults {
      static let shared = Defaults()
      @Published var showDanmu = true
  }
  #{sources}
  final class Provider: MaskProvider {
      var starts = 0
      var stops = 0
      func start() { assert(Thread.isMainThread); starts += 1 }
      func stop() { assert(Thread.isMainThread); stops += 1 }
      @MainActor func getMask(for time: CMTime, frame: CGRect, onGet: @escaping @MainActor @Sendable (CALayer) -> Void) { onGet(CALayer()) }
      func needVideoOutput() -> Bool { false }
      func setVideoOutout(ouput: AVPlayerItemVideoOutput) { }
      func preferFPS() -> Int { 10 }
  }
  @main struct Check {
      @MainActor static func main() {
          let provider = Provider()
          let view = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
          let first = AVPlayer()
          let second = AVPlayer()
          var plugin: MaskViewPugin? = MaskViewPugin(maskView: view, maskProvider: provider)
          plugin!.playerDidChange(player: first)
          let stops = provider.stops
          plugin!.playerDidChange(player: second)
          assert(provider.starts == 2 && provider.stops == stops + 1)
          view.layer.mask = CALayer()
          weak let released = plugin
          plugin = nil
          assert(released == nil && provider.stops == stops + 2 && view.layer.mask == nil)
          print("PASS: actual mask plugin switches players and cleans up on isolated teardown")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-mask-ui-check-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6',
    '-parse-as-library', '-sdk', sdk.strip, '-target', 'arm64-apple-tvos18.6-simulator',
    '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: mask UI Swift 6 compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: mask lifecycle regression' unless status.success?
  end
end
puts 'PASS: actual mask plugin and callback protocol compile in Swift 6 with native tvOS frameworks'
