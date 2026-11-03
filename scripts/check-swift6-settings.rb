require 'open3'

root = File.expand_path('..', __dir__)
settings = File.read("#{root}/BilibiliLive/Component/Settings.swift")
settings = settings.gsub(/^import (Combine|SwiftUI)\n/, '')
settings = settings.sub(/@MainActor\nclass Defaults \{.*?\n\}\n/m, '')
wrappers = File.read("#{root}/BilibiliLive/Extensions/UserDefault+..swift")
# Redirect persistence only, so the check cannot modify the app's preferences.
wrappers = wrappers.gsub('UserDefaults = .standard', 'UserDefaults = UserDefaults(suiteName: testSuite)!')
wrappers = wrappers.gsub('UserDefaults.standard', 'UserDefaults(suiteName: testSuite)!')
speed = File.read("#{root}/BilibiliLive/Component/Player/Plugins/SpeedChangerPlugin.swift")
speed = speed[speed.index('struct PlaySpeed:')..]
view = File.read("#{root}/BilibiliLive/Module/Personal/SettingsViewController.swift")
models = view[/    final class SectionModel:.*?(?=    private var sections:)/m]
abort 'FAIL: settings snapshot models missing' unless models
builder = File.read("#{root}/BilibiliLive/Vendor/ArrayBuilder.swift")
abort 'FAIL: shared settings must not use unsafe isolation exemptions' if settings.match?(/unchecked|nonisolated\(unsafe\)/)

swift = <<~SWIFT
  import Foundation
  import Synchronization
  extension Notification.Name {
      static let danmuMaskChanged = Notification.Name("fixture.danmuMaskChanged")
  }
  let testSuite = "atv-swift6-settings-" + UUID().uuidString
  #{wrappers}
  #{speed}
  #{settings}
  #{builder}
  #{models}
  func requireSendable<T: Sendable>(_ value: T) {}
  await MainActor.run {
      let first = CellModel(title: "Toggle", desp: "开", action: nil)
      let second = CellModel(title: "Toggle", desp: "关", action: nil)
      let section = SectionModel(title: "General") { first }
      requireSendable(first)
      requireSendable(section)
      first.isToggle = true
      assert(first == second && Set([first, second]).count == 1)
      assert(section.items.first?.isToggle == true)
      assert(first.desp() == "开")
  }
  defer { UserDefaults(suiteName: testSuite)!.removePersistentDomain(forName: testSuite) }
  assert(Settings.mediaQuality == .quality_1080p)
  assert(Settings.danmuArea == .style_75)
  assert(Settings.continuePlay && !Settings.preferAvc)
  Settings.preferAvc = true
  assert(UserDefaults(suiteName: testSuite)!.bool(forKey: "Settings.preferAvc"))
  Settings.danmuArea = .style_25
  assert(Settings.danmuArea == .style_25)
  Settings.mediaPlayerSpeed = PlaySpeed(name: "2X", value: 2)
  assert(Settings.mediaPlayerSpeed.value == 2)
  Settings.clearHistory()
  DispatchQueue.concurrentPerform(iterations: 100) { index in
      Settings.addHistory("query-\\(index)", limitSize: 200)
      Settings.danmuAILevel = Int32(index)
      _ = Settings.danmuAILevel
  }
  assert(Settings.searchHistories.count == 100)
  assert(Set(Settings.searchHistories).count == 100)
  Settings.addHistory("query-0", limitSize: 200)
  assert(Settings.searchHistories.first == "query-0" && Settings.searchHistories.count == 100)
  Settings.clearHistory()
  assert(Settings.searchHistories.isEmpty)
  print("PASS: Swift 6 settings compilation, original defaults/keys, round trips and atomic concurrent histories")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: Swift 6 settings regression' unless status.success?
