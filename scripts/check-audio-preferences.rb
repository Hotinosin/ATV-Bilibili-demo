#!/usr/bin/env ruby
require 'tempfile'
root = File.expand_path('..', __dir__)
settings = File.read("#{root}/BilibiliLive/Component/Settings.swift")
policy = settings[/enum AudioPreference:.*?\n\}/m]
abort 'FAIL: ordered audio preference policy missing' unless policy
Tempfile.create(['audio-preferences', '.swift']) do |file|
  file.write "import Foundation\n#{policy}\n"
  file.write <<~SWIFT
    var order: [AudioPreference] = []
    AudioPreference.toggle(.hiRes, in: &order)
    AudioPreference.toggle(.dolby, in: &order)
    assert(order == [.hiRes, .dolby])
    AudioPreference.toggle(.hiRes, in: &order)
    assert(order == [.dolby])
    AudioPreference.toggle(.hiRes, in: &order)
    assert(order == [.dolby, .hiRes])
    assert(AudioPreference.rank("flac", order: [.hiRes, .dolby]) == 0)
    assert(AudioPreference.rank("ec-3", order: [.hiRes, .dolby]) == 1)
    assert(AudioPreference.rank("mp4a.40.2", order: [.hiRes, .dolby]) == 2)
    assert(AudioPreference.rank("AAC (128 kbps)", order: []) < AudioPreference.rank("Hi-Res FLAC (900 kbps)", order: []))
    assert(AudioPreference.rank("Dolby Audio (384 kbps)", order: [.dolby]) == 0)
    assert(AudioPreference.migratedOrder(legacyEnabled: true) == [.dolby, .hiRes])
    assert(AudioPreference.migratedOrder(legacyEnabled: false).isEmpty)
    let saved = try JSONEncoder().encode(order)
    let restored = try JSONDecoder().decode([AudioPreference].self, from: saved)
    assert(restored == order)
    AudioPreference.toggle(.dolby, in: &order)
    AudioPreference.toggle(.hiRes, in: &order)
    assert(order.isEmpty)
    let formats = ["ec-3", "flac", "mp4a.40.2"]
    func preferred(_ available: [String], _ order: [AudioPreference]) -> String? {
        available.min { AudioPreference.rank($0, order: order) < AudioPreference.rank($1, order: order) }
    }
    assert(preferred(formats, [.hiRes, .dolby]) == "flac")
    assert(preferred(formats, [.dolby, .hiRes]) == "ec-3")
    assert(preferred(["ec-3", "mp4a.40.2"], [.hiRes]) == "mp4a.40.2")
    assert(preferred(["ec-3", "mp4a.40.2"], [.hiRes, .dolby]) == "ec-3")
    assert(preferred([], [.hiRes]) == nil)
  SWIFT
  file.flush
  abort 'FAIL: audio preference behavior' unless system('swift', '-module-cache-path', '/tmp/atv-player-module-cache', file.path)
end
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
warmup = File.read("#{root}/BilibiliLive/Component/Video/PlayerMediaWarmup.swift")
menu = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoQualityPlugin.swift")
page = File.read("#{root}/BilibiliLive/Module/Personal/SettingsViewController.swift")
abort 'FAIL: playlist and warmup must use ordered audio preferences' unless loader.include?('AudioPreference.rank') && warmup.include?('Settings.audioPreferences')
abort 'FAIL: missing separate video/audio menus and native audio selection' unless menu.include?('UIMenu(title: "音频"') && menu.include?('UIMenu(title: "视频"') && menu.include?('loadMediaSelectionGroup(for: .audible)') && menu.include?('item.select(option, in: group)')
%w[视频 音频].each do |title|
  abort "FAIL: #{title} must be an inline section, not another submenu" unless menu.include?("UIMenu(title: \"#{title}\", options: [.displayInline], children:")
end
abort 'FAIL: audio preferences must be a submenu with fallback guidance' unless menu.include?('UIMenu(title: "音频偏好"') && menu.include?('按勾选顺序播放，不可用时自动回退。')
abort 'FAIL: preference actions must keep the menu open' unless menu.include?('.keepsMenuPresented')
abort 'FAIL: AVKit transport menus cannot contain deferred elements' if menu.include?('UIDeferredMenuElement')
abort 'FAIL: AV1 toggle must be separated inside codec preferences' unless menu.include?('UIMenu(title: "编码偏好", children: [codecChoices, codecRestrictions])') && menu.include?('options: [.displayInline], children: [disableAV1]')
abort 'FAIL: AV1 toggle must not remain in the top-level video section' if menu.include?('[qualityPreference, codecPreference, disableAV1]')
audio_handler = menu[/UIAction\(title: preference.title.*?\n            \}/m]
av1_handler = menu[/let disableAV1 = UIAction.*?\n        \}/m]
abort 'FAIL: toggles must not replace the open transport menu' if [audio_handler, av1_handler].compact.any? { |handler| handler.include?('refreshMenus()') }
abort 'FAIL: audio loading must be reached through actual player lifecycle' unless menu.match?(/func playerDidChange\(player: AVPlayer\).*?playerItemDidChange\(playerItem: item\)/m)
abort 'FAIL: duplicate global playback options remain' if page.include?('SectionModel(title: "音视频")') || page.include?('Toggle(title: "无损音频和杜比全景声"')
abort 'FAIL: progress controls must migrate without losing their entries' if page.include?('SectionModel(title: "进度控制")')
%w[Settings.continuePlay Settings.autoSkip Settings.continouslyPlay Settings.enableSponsorBlock].each do |setting|
  abort "FAIL: missing migrated control #{setting}" unless menu.include?(setting)
end
puts 'PASS: ordered audio preferences, fallback, legacy migration and menu wiring'
