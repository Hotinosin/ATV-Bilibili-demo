require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/Personal/SettingsViewController.swift")
models = source[/    final class SectionModel:.*?(?=    private var sections:)/m]
views = source[/private struct SettingsScreen:.*?(?=extension FeedDisplayStyle)/m]
fade = File.read("#{root}/BilibiliLive/Component/View/CommentListView.swift")[/extension View \{.*?(?=\n@MainActor)/m]
builder = File.read("#{root}/BilibiliLive/Vendor/ArrayBuilder.swift")
abort 'FAIL: actual SwiftUI settings source missing' unless models && views
swift = <<~SWIFT
  import UIKit
  import SwiftUI
  #{builder}
  let EVENT_COLLECTION_TO_TOP = Notification.Name("fixture.top")
  #{fade}
  @MainActor final class SettingsViewController {
      #{models}
  }
  #{views}
  @main struct Check {
      @MainActor static func main() {
          var enabled = false
          let toggle = SettingsViewController.CellModel(title: "Toggle", desp: enabled ? "开" : "关") { update in
              enabled.toggle()
              update()
          }
          toggle.isToggle = true
          let action = SettingsViewController.CellModel(title: "Quality", desp: "1080p", action: nil)
          let section = SettingsViewController.SectionModel(title: "General") { toggle; action }
          let host = UIHostingController(rootView: SettingsScreen(sections: [section], onMenu: {}))
          host.loadViewIfNeeded()
          host.view.frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
          host.view.setNeedsLayout()
          host.view.layoutIfNeeded()
          let size = host.sizeThatFits(in: CGSize(width: 1920, height: 1080))
          assert(size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0)
          var updates = 0
          toggle.action? { updates += 1 }
          assert(enabled && toggle.desp() == "开" && updates == 1)
          toggle.action? { updates += 1 }
          assert(!enabled && toggle.desp() == "关" && updates == 2)
          print("PASS: actual SwiftUI settings hosts with finite layout and preserves setting action updates")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-swiftui-settings-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: SwiftUI settings compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: SwiftUI settings runtime' unless status.success?
  end
end
puts 'PASS: actual SwiftUI settings compile under Swift 6'
