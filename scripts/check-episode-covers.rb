source = File.read(File.expand_path('../BilibiliLive/Component/Video/VideoDetailViewController.swift', __dir__))
paths = source.scan(/let info = try await WebRequest\.requestBangumiInfo\([^\n]+\)\n\s*try checkFetch\(generation\)\n\s*episodeCovers = Dictionary\(info\.episodes\.map/)
abort 'FAIL: all three web season/episode paths must preserve episode covers' unless paths.length == 3
abort 'FAIL: detail and playback must use episode-specific covers' unless source.scan(/episodeCovers\[\$0\]/).length == 3
puts 'PASS: web episode covers retained for detail, sequence and direct episode playback (source contract)'
