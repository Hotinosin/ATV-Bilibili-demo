#!/usr/bin/env ruby
require 'open3'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/SidxParseUtil.swift")
test = <<~SWIFT
  func be(_ n: UInt64, _ count: Int) -> [UInt8] {
      (0..<count).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }
  }
  func box(version: UInt8 = 0, scale: UInt64 = 1000, first: UInt64 = 0, reference: UInt64 = 100) -> Data {
      let width = version == 0 ? 4 : 8
      let body = [version, 0, 0, 0] + be(1, 4) + be(scale, 4) + be(0, width) + be(first, width) + be(0, 2) + be(1, 2) + be(reference, 4) + be(2000, 4) + be(0x90000000, 4)
      return Data(be(UInt64(body.count + 8), 4) + Array("sidx".utf8) + body)
  }
  let good = box()
  assert(SidxParseUtil.processIndexData(data: good)?.segments.first?.size == 100)
  assert(SidxParseUtil.processIndexData(data: box(version: 1)) != nil)
  for n in 0..<good.count { assert(SidxParseUtil.processIndexData(data: Data(good.prefix(n))) == nil) }
  assert(SidxParseUtil.processIndexData(data: box(scale: 0)) == nil)
  assert(SidxParseUtil.processIndexData(data: box(version: 2)) == nil)
  assert(SidxParseUtil.processIndexData(data: box(version: 1, first: UInt64.max)) == nil)
  assert(SidxParseUtil.processIndexData(data: box(reference: 0x80000064)) == nil)
  assert(SidxParseUtil.processIndexData(data: Data([0,0,0,2,255,255,255,255])) == nil)
  for n in 0..<2048 { _ = SidxParseUtil.processIndexData(data: Data((0..<(n % 120)).map { _ in UInt8.random(in: 0...255) })) }
  print("PASS: SIDX valid versions, truncation, invalid sizes, overflow and malformed input")
SWIFT
output, status = Open3.capture2e('swift', '-module-cache-path', '/tmp/atv-sidx-check', '-', stdin_data: source + "\n" + test)
puts output
abort 'FAIL: SIDX safety' unless status.success?
