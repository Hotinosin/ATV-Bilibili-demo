root = File.expand_path('..', __dir__)
source = File.read(File.join(root, 'BilibiliLive/Component/Video/Plugins/VideoCollectionInfoPlugin.swift'))
abort 'FAIL: replacing AVPlayer must not remove the installed collection tab' if source.include?('func playerDidCleanUp(')
%w[playerWillCleanUp playerDidDismiss].each do |callback|
  abort "FAIL: #{callback} must remove the collection tab" unless source.match?(/func #{callback}\([^)]*\) \{\s*removeInfoViewController\(\)/)
end
abort 'FAIL: collection tab installation missing' unless source.include?('controllers.append(infoViewController)')
puts 'PASS: collection tab survives player replacement; plugin teardown and dismissal still remove it'
info = File.read(File.join(root, 'BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift'))
model = File.read(File.join(root, 'BilibiliLive/Component/Video/VideoPlayerViewModel.swift'))
abort 'FAIL: introduction must refresh for a new item and ignore missing items' unless info.include?('guard let item = player.currentItem, configuredItem !== item else { return }') && info.include?('func playerItemDidChange(playerItem: AVPlayerItem)')
abort 'FAIL: introduction metadata needs a detail-request fallback' unless model.match?(/else \{\s*plugins.insert\(BVideoInfoPlugin\(title: playInfo.title/)
puts 'PASS: introduction has item-aware metadata and a missing-detail fallback'
puts 'NOTE: source lifecycle check, not real playback acceptance'
