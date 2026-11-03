# Run with: ruby scripts/check-danmu-cache.rb
require "open3"

source = File.read(File.expand_path("../BilibiliLive/Component/Video/VideoDanmuProvider.swift", __dir__))
filters = %w[segmentDanmus segmentStatuses].map do |name|
  source[/#{name} = #{name}\.filter \{ (.+) \}/, 1] or abort("Missing #{name} cache filter")
end

# Execute the actual Swift filter expressions, rather than a Ruby approximation.
checks = filters.map do |expression|
  <<~SWIFT
    for sidx in [1, 2, 20, 100, 3, 1] {
        let cached = Dictionary(uniqueKeysWithValues: (1...120).map { ($0, true) })
        let retained = cached.filter { #{expression} }
        assert(Set(retained.keys) == Set(max(1, sidx - 1)...(sidx + 1)))
        assert(retained.count <= 3)
    }
  SWIFT
end.join("\n")
output, errors, status = Open3.capture3("swift", "-module-cache-path", "/tmp/atv-danmu-check-cache", "-",
                                      stdin_data: checks)
abort(errors + output) unless status.success?
puts "Danmu cache checks passed: start, forward, large seek and rewind."

# Static regression checks for the mask task lifecycle; not a runtime leak test.
mask = File.read(File.expand_path("../BilibiliLive/Component/Video/MaskProvider/BMaskProvider.swift", __dir__))
initializer = mask.split("    init(", 2).last.split("    func start()", 2).first
abort("Mask processing must not start eagerly") if initializer.include?("downloadTask = Task")
stop = mask.split("    func stop()", 2).last.split("    deinit", 2).first
abort("Mask cleanup missing") unless stop.include?("downloadTask?.cancel()") && stop.include?("maskFrames.removeAll()")
abort("Cancelled mask task can replace frames") unless mask.include?("self.decodeGeneration == token") && mask.include?("guard !Task.isCancelled, let self")
abort("Mask must release decoded paths and compressed data on stop") unless stop.include?("decodeTask?.cancel()") && stop.include?("maskData = nil")
abort("Mask must decode only its playback window") unless mask.include?('guard window.contains(time) else { continue }') && mask.include?('self.maskFrames = frames')
window = mask[/    nonisolated static func frameWindow\(.*?\n    \}/m] or abort 'Missing frame window'
swift = <<~SWIFT
  enum Probe { #{window} }
  assert(Probe.frameWindow(at: 0) == 0...20_000)
  assert(Probe.frameWindow(at: 60_000) == 50_000...80_000)
  assert(Probe.frameWindow(at: UInt32.max).upperBound == UInt32.max)
  for time: UInt32 in [0, 1000, 600_000, 1000, UInt32.max] {
      let window = Probe.frameWindow(at: time)
      assert(window.contains(time) && window.upperBound - window.lowerBound <= 30_000)
  }
SWIFT
output, errors, status = Open3.capture3('swift', '-module-cache-path', '/tmp/atv-danmu-check-cache', '-', stdin_data: swift)
abort(errors + output) unless status.success?
puts "Mask lifecycle source checks passed."
