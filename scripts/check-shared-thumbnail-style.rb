root = File.expand_path('..', __dir__)
feed = File.read("#{root}/BilibiliLive/Component/Feed/FeedCardView.swift")
discovery = File.read("#{root}/BilibiliLive/Component/Video/Plugins/VideoPlayerDiscoveryInfoViewController.swift")
[feed, discovery].each do |source|
  abort 'FAIL: thumbnail must use shared appearance and parallax' unless source.include?('.videoThumbnailAppearance(focused: focused)') && source.include?('focusParallax: true')
end
abort 'FAIL: discovery must not scale the whole card independently' if discovery.include?('.scaleEffect(')
abort 'FAIL: shared radius/scale changed' unless feed.include?('cornerRadius: lessBigSornerRadius') && feed.include?('focused ? prominentFocusScale : 1')
puts 'PASS: browsing and discovery thumbnails share radius, focus scale, highlight and parallax (source contract only)'
