root = File.expand_path('../BilibiliLive/Component/Video', __dir__)
%w[Plugins/VideoPlayerInfoTabsPlugin.swift Plugins/VideoPlayerActionInfoViewController.swift VideoEpisodeInfoViewController.swift].each do |path|
  source = File.read("#{root}/#{path}")
  before_load = source.split('override func viewDidLoad').first
  abort "FAIL: #{path} must declare its height before view loading" unless before_load.include?('preferredContentSize = CGSize(width: 0, height: 280)')
  abort "FAIL: #{path} must avoid automatic host safe-area offsets" unless source.include?('host.safeAreaRegions = []')
end
comments = File.read("#{root}/../View/CommentListView.swift")
tabs = File.read("#{root}/Plugins/VideoPlayerInfoTabsPlugin.swift")
abort 'FAIL: removed discovery tabs retain unused state or requests' if tabs.split('final class VideoEpisodeInfoPlugin').first.match?(/Discovery|relatedCandidates|uploader|requestUpSpaceVideo|sequenceProvider/)
style = File.read("#{root}/Plugins/VideoPlayerDiscoveryInfoViewController.swift")
abort 'FAIL: unused discovery controller remains' if style.match?(/UIViewController|DiscoveryPanel|struct Entry/)
abort 'FAIL: compact comment spacing missing' unless comments.include?('compact ? 24') && comments.include?('.scrollViewportFade(reservesVerticalSpace: false)')
puts 'PASS: custom player panels declare 280pt height before loading; compact comments avoid doubled margins (source contract only)'
