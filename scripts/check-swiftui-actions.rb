require 'open3'
require 'tmpdir'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/Plugins/VideoPlayerActionInfoViewController.swift")
card = source.split('final class VideoPlayerActionInfoViewController:').first
swift = <<~SWIFT
  import UIKit
  import SwiftUI
  let prominentFocusScale: CGFloat = 1.06
  let moreLittleSornerRadius: CGFloat = 20
  #{card}
  @main struct Check {
      @MainActor static func main() {
          for focused in [false, true] {
              for enabled in [false, true] {
                  let model = ActionCardModel(title: "收藏视频", valueText: "456", imageName: "star", selectedImageName: "star.fill", isOn: enabled)
                  let host = UIHostingController(rootView: VideoPlayerActionCard(model: model, focused: focused))
                  host.loadViewIfNeeded()
                  host.view.frame = CGRect(x: 0, y: 0, width: 260, height: 210)
                  host.view.layoutIfNeeded()
                  let size = host.sizeThatFits(in: CGSize(width: 260, height: 210))
                  assert(size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0)
              }
          }
          print("PASS: actual SwiftUI action cards host focused/unfocused and on/off states")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-action-card-') do |dir|
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', "#{dir}/check", '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: action card compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', "#{dir}/check")
    puts output
    abort 'FAIL: action card hosting' unless status.success?
  end
end
puts 'PASS: actual SwiftUI action presentation compiles in Swift 6' unless ARGV.include?('--simulator')
