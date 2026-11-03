#!/usr/bin/env ruby
# Prevent available subtitles from becoming automatically selected HLS renditions.
source = File.read(File.expand_path('../BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift', __dir__))
subtitle_method = source.split('private func addSubtitleData', 2).last&.split('private func setBilibili', 2)&.first
abort 'FAIL: subtitle playlist builder missing' unless subtitle_method
rendition = subtitle_method.lines.find { |line| line.include?('#EXT-X-MEDIA:TYPE=SUBTITLES') }
abort 'FAIL: subtitles must remain manual selections' unless rendition&.include?('AUTOSELECT=NO,DEFAULT=NO')
abort 'FAIL: implicit first-subtitle preference remains' if source.include?('hasPreferSubtitleAdded')
abort 'FAIL: AI language normalization removed' unless subtitle_method.include?('lang.dropFirst(3)')
abort 'FAIL: subtitle URI removed' unless rendition.include?('URI=')
puts 'PASS: subtitle renditions remain available without automatic/default selection'
playback = File.read(File.expand_path('../BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift', __dir__))
prepare = playback.split('func prepare(toPlay', 2).last
abort 'FAIL: previous subtitle Off state is not captured' unless prepare&.include?('previousItem.currentMediaSelection.selectedMediaOption(in: group) == nil')
restore = prepare.index('playerItem.select(nil, in: group)')
install = prepare.index('let player = AVPlayer(playerItem: playerItem)')
abort 'FAIL: subtitle Off must be restored before installing the player' unless restore && install && restore < install
abort 'FAIL: audio automatic selection must not be disabled' if prepare.include?('appliesMediaSelectionCriteriaAutomatically = false')
puts 'PASS: subtitle Off is restored before player installation without disabling audio preferences'
