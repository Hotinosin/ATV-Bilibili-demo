root = File.expand_path('../BilibiliLive', __dir__)
files = %w[
  Component/View/CommentListView.swift
  Component/CategoryDrawer.swift
  Component/Menu/MainSidebarView.swift
  Component/Feed/FeedCollectionViewController.swift
  Component/Video/ReplyDetailViewController.swift
  Module/ViewController/FeedFlowScreen.swift
  Module/ViewController/FollowingDynamicsViewController.swift
  Module/Personal/SettingsViewController.swift
  Module/Personal/FollowUpsViewController.swift
  Module/Personal/SearchResultViewController.swift
]
files.each do |file|
  abort "FAIL: missing shared viewport fade in #{file}" unless File.read(File.join(root, file)).include?('.scrollViewportFade(')
end
%w[Component/View/HorizontalChoiceRow.swift Component/Video/DetailRelatedVideos.swift Component/Video/VideoEpisodeInfoViewController.swift Component/Video/Plugins/VideoPlayerActionInfoViewController.swift Component/Video/Plugins/VideoPlayerDiscoveryInfoViewController.swift].each do |file|
  abort "FAIL: horizontal player thumbnails must not fade vertically in #{file}" if File.read(File.join(root, file)).include?('.scrollViewportFade(')
end
source = File.read(File.join(root, files.first))
abort 'FAIL: missing bounded fade band or default length' unless source.include?('fadeLength: CGFloat = 24') && source.include?('min(0.1, fadeLength / max(1, geometry.size.height))')
abort 'FAIL: missing content breathing room' unless source.include?('contentMargins(.vertical, reservesVerticalSpace ? 32 : 0, for: .scrollContent)')
detail = File.read(File.join(root, 'Component/Video/ReplyDetailViewController.swift'))
['withAnimation(.easeInOut(duration: 0.3))', 'anchor: .center', '.animation(.easeOut(duration: 0.18), value: focused)'].each do |parameter|
  abort "FAIL: comment list/detail animation mismatch: #{parameter}" unless source.include?(parameter) && detail.include?(parameter)
end
abort 'FAIL: reply detail focus must drive scrolling' unless detail.include?('.onChange(of: focusedReply)') && detail.include?('.focused($focusedReply, equals: "root")') && detail.include?('.focused($focusedReply, equals: "child.')
puts 'PASS: internal scroll surfaces share bounded vertical fading and content margins'
puts 'NOTE: source coverage only; visual/focus acceptance remains separate'
