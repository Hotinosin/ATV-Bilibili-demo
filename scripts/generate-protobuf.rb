require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
plugin = ENV.fetch('PROTOC_GEN_SWIFT', 'protoc-gen-swift')
version, status = Open3.capture2e(plugin, '--version')
abort 'Expected protoc-gen-swift 1.35.1 (matching Package.resolved)' unless status.success? && version.strip == 'protoc-gen-swift 1.35.1'
compiler, status = Open3.capture2e('protoc', '--version')
abort 'Expected libprotoc 36.2' unless status.success? && compiler.strip == 'libprotoc 36.2'
Dir.mktmpdir('atv-protobuf-') do |dir|
  output_dir = ARGV.include?('--check') ? dir : "#{root}/BilibiliLive/Request"
  output, status = Open3.capture2e('protoc', '-I', "#{root}/Protos",
    "--plugin=protoc-gen-swift=#{plugin}", "--swift_out=#{output_dir}",
    "#{root}/Protos/dm.proto", "#{root}/Protos/dmView.proto")
  abort output unless status.success?
  if ARGV.include?('--check')
    %w[dm.pb.swift dmView.pb.swift].each do |name|
      abort "FAIL: regenerate #{name}" unless File.binread("#{dir}/#{name}") == File.binread("#{root}/BilibiliLive/Request/#{name}")
    end
  end
end
puts 'PASS: protobuf generation matches pinned tools and schemas'
