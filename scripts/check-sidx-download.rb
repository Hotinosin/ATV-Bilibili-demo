#!/usr/bin/env ruby
require 'open3'
require 'tmpdir'
require 'socket'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
method = source[/    private static func downloadIndex\(.*?\n    \}/m] or abort 'Missing bounded index downloader'
server = TCPServer.new('127.0.0.1', 0)
port = server.addr[1]
worker = Thread.new do
  loop do
    socket = server.accept
    begin
      header = ''
      header << socket.read(1) until header.end_with?("\r\n\r\n")
      path = header.lines.first.split[1]
      status = path == '/ignored' ? 200 : 206
      range = path == '/wrong-range' ? '20-23' : '10-13'
      total = { '/invalid-total' => '12', '/unknown-total' => '*' }.fetch(path, '100')
      encoding = path == '/encoded' ? "Content-Encoding: gzip\r\n" : ''
      data = path == '/short' ? 'ab' : (path == '/overflow' ? 'abcde' : 'abcd')
      length = path == '/overflow' ? '' : "Content-Length: #{data.bytesize}\r\n"
      socket.write("HTTP/1.1 #{status} OK\r\n#{length}#{encoding}Content-Range: bytes #{range}/#{total}\r\nConnection: close\r\n\r\n#{data}")
    rescue Errno::EPIPE, Errno::ECONNRESET
    ensure
      socket.close
    end
  end
rescue IOError, Errno::EBADF
end
swift = <<~SWIFT
  import Foundation
  enum Probe {
      static let session = URLSession.shared
      #{method.sub('private static', 'static')}
  }
  @main struct Check {
      static func main() async throws {
          let base = "http://127.0.0.1:#{port}"
          let good = try await Probe.downloadIndex(url: URL(string: base + "/good")!, range: "10-13")
          assert(good?.bytes == Data("abcd".utf8) && good?.totalLength == 100)
          let unknown = try await Probe.downloadIndex(url: URL(string: base + "/unknown-total")!, range: "10-13")
          assert(unknown?.bytes == Data("abcd".utf8) && unknown?.totalLength == nil)
          for path in ["ignored", "wrong-range", "short", "overflow", "invalid-total", "encoded"] {
              let result = try await Probe.downloadIndex(url: URL(string: base + "/" + path)!, range: "10-13")
              assert(result == nil)
          }
          for range in ["", "-1-3", "3-1", "0-1048576", "0-9223372036854775807"] {
              let result = try await Probe.downloadIndex(url: URL(string: base + "/good")!, range: range)
              assert(result == nil)
          }
          print("PASS: index download rejects ignored/wrong ranges, short/oversized bodies and invalid bounds")
      }
  }
SWIFT
begin
  Dir.mktmpdir('sidx-download') do |dir|
    transport = File.read("#{root}/BilibiliLive/Component/Player/MediaRangeTransport.swift")
    output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-sidx-check', '-o', "#{dir}/check", '-', stdin_data: transport + "\n" + swift)
    abort output unless status.success?
    output, status = Open3.capture2e("#{dir}/check")
    puts output
    abort 'FAIL: bounded index download' unless status.success?
  end
ensure
  server.close
  worker.join
end
