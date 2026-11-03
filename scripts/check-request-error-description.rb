require 'open3'
require 'tmpdir'

source = File.read(File.expand_path('../BilibiliLive/Request/WebRequest.swift', __dir__))
error = source[/enum RequestError: LocalizedError \{.*?(?=\nenum ValidationError)/m] or abort 'FAIL: production error missing'
Dir.mktmpdir('atv-request-error-') do |dir|
  path = File.join(dir, 'main.swift')
  File.write(path, "import Foundation\n" + error + <<~SWIFT)
    assert(RequestError.decodeFail(message: "storage unavailable").localizedDescription == "storage unavailable")
    assert(RequestError.statusFail(code: -101, message: "expired").localizedDescription.contains("-101"))
    assert(!RequestError.networkFail.localizedDescription.isEmpty)
  SWIFT
  output, status = Open3.capture2e('xcrun', 'swift', '-module-cache-path', File.join(dir, 'modules'), path)
  abort output unless status.success?
end
puts 'PASS: production request errors expose actionable localized descriptions'
