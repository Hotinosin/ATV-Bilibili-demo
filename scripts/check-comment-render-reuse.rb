require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Component/View/CommentListView.swift', __dir__))
method = source[/    func updateUIView\(_ cell: CompactReplyCell, context: Context\) \{.*?\n    \}/m]
abort 'FAIL: production comment bridge missing' unless method
swift = <<~SWIFT
  import Foundation
  enum Replys { struct Reply: Hashable { let id: Int; let text: String } }
  @MainActor final class CompactReplyCell {
      var configurations = 0
      var presentationFocused: Bool?
      func config(replay: Replys.Reply) { configurations += 1 }
  }
  @MainActor struct Probe {
      var reply: Replys.Reply
      var focused: Bool
      final class Coordinator { var renderedReply: Replys.Reply? }
      struct Context { let coordinator: Coordinator }
      #{method}
  }
  await MainActor.run {
      let cell = CompactReplyCell()
      let context = Probe.Context(coordinator: Probe.Coordinator())
      var probe = Probe(reply: .init(id: 1, text: "first"), focused: false)
      probe.updateUIView(cell, context: context)
      assert(cell.configurations == 1 && cell.presentationFocused == false)
      for index in 0..<100 {
          probe.focused = index.isMultiple(of: 2)
          probe.updateUIView(cell, context: context)
      }
      assert(cell.configurations == 1)
      probe.reply = .init(id: 1, text: "updated")
      probe.updateUIView(cell, context: context)
      assert(cell.configurations == 2)
  }
  print("PASS: production comment bridge reuses parsed content across 100 focus updates and reconfigures changed replies")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: comment render reuse regression' unless status.success?
