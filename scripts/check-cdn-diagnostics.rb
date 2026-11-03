#!/usr/bin/env ruby
require 'open3'
require 'tmpdir'
require 'socket'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/CDNDiagnostics.swift")
# Compile production logic with only app-specific configuration/logging stubbed.
source = source.sub("import Alamofire\n", '')
source = source.gsub('config.headers = HTTPHeaders(["User-Agent": Keys.userAgent])', '')
source = source.sub('private static func probe(', 'static func probe(')
server = TCPServer.new('127.0.0.1', 0)
port = server.addr[1]
worker = Thread.new do
  loop do
    socket = server.accept
    begin
      header = ''
      header << socket.read(1) until header.end_with?("\r\n\r\n")
      path = header.lines.first.split[1]
      raise 'Missing requested range' unless header.include?('Range: bytes=0-3')
      status = path == '/503' ? 503 : (path == '/ignored' ? 200 : 206)
      range = case path
              when '/wrong-range' then 'bytes 1-4/100'
              when '/bad-total' then 'bytes 0-3/2'
              when '/malformed' then 'bytes 0-3/foo/100'
              when '/small-resource' then 'bytes 0-1/2'
              else 'bytes 0-3/100'
              end
      data = case path
             when '/503', '/ignored' then 'x' * (3 * 1024 * 1024)
             when '/overflow' then 'abcde'
             when '/short', '/small-resource' then 'ab'
             else 'abcd'
             end
      length = ['/overflow', '/short'].include?(path) ? '' : "Content-Length: #{data.bytesize}\r\n"
      socket.write("HTTP/1.1 #{status} Test\r\n#{length}Content-Range: #{range}\r\nConnection: close\r\n\r\n")
      socket.write(data)
    rescue Errno::EPIPE, Errno::ECONNRESET
    ensure
      socket.close
    end
  end
rescue IOError, Errno::EBADF
end

swift = <<~SWIFT
  import Foundation
  enum Keys { static let referer = "https://www.bilibili.com/" }
  enum BVideoUrlUtils { static func isPCDN(_ url: String) -> Bool { false } }
  enum Logger { static func info(_ message: String) {} }
  #{source}
  @main struct Check {
      static func main() async {
          let base = "http://127.0.0.1:#{port}"
          let good = await CDNDiagnostics.probe(url: base + "/good", bytes: 4, session: .shared)
          assert(good.error == nil && good.bytes == 4 && good.mbps != nil)
          let small = await CDNDiagnostics.probe(url: base + "/small-resource", bytes: 4, session: .shared)
          assert(small.error == nil && small.bytes == 2)
          for path in ["503", "ignored", "wrong-range", "bad-total", "malformed", "short", "overflow"] {
              let result = await CDNDiagnostics.probe(url: base + "/" + path, bytes: 4, session: .shared)
              assert(result.error != nil && result.bytes == 0 && result.mbps == nil, "Accepted \\(path)")
          }
          print("PASS: CDN normal 206 succeeds; HTTP 503, ignored Range oversize, invalid ranges, short and overflowing streams fail")
      }
  }
SWIFT
begin
  Dir.mktmpdir('cdn-diagnostics') do |dir|
    output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-cdn-check', '-o', "#{dir}/check", '-', stdin_data: swift)
    abort output unless status.success?
    output, status = Open3.capture2e("#{dir}/check")
    puts output
    abort 'FAIL: CDN diagnostics' unless status.success?
  end
ensure
  server.close
  worker.join
end
