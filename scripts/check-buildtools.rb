require 'open3'
root = File.expand_path('..', __dir__)
package = "#{root}/BuildTools"
scratch = '/tmp/atv-buildtools-swift6'
output, status = Open3.capture2e('swift', 'build', '--package-path', package, '--scratch-path', scratch)
abort output unless status.success?
path, status = Open3.capture2e('swift', 'build', '--package-path', package, '--scratch-path', scratch, '--show-bin-path')
abort path unless status.success?
tool = File.join(path.strip, 'swiftformat')
unless File.executable?(tool)
  output, status = Open3.capture2e('swift', 'run', '--package-path', package, '--scratch-path', scratch, 'swiftformat', '--version')
  abort output unless status.success?
end
version, status = Open3.capture2e(tool, '--version')
abort 'FAIL: formatter version changed' unless status.success? && version.strip == '0.55.5'
fixture = "actor Counter{private var value=0;func increment(){value += 1}}\n"
formatted, errors, status = Open3.capture3(tool, '--swiftversion', '6', stdin_data: fixture)
abort errors unless status.success?
again, errors, status = Open3.capture3(tool, '--swiftversion', '6', stdin_data: formatted)
abort errors unless status.success?
abort 'FAIL: formatter output or idempotence' unless formatted.include?('actor Counter') && formatted.include?('func increment()') && formatted == again
puts 'PASS: Swift 6 BuildTools build and locked SwiftFormat actual Swift 6 input/idempotence'
