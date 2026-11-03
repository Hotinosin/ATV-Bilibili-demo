require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Component/View/CommentListView.swift', __dir__))
method = source[/    func updateUIView\(_ label: UILabel, context: Context\) \{.*?\n    \}/m]
abort 'FAIL: production comment bridge missing' unless method
# Only UIKit rendering is substituted; execute the production cache gate and writes.
method = method.sub(/            label.numberOfLines.*?(?=            context.coordinator.renderedReply)/m, "            label.render()\n")
swift = <<~SWIFT
  import Foundation
  enum Replys { struct Reply: Hashable { let id: Int; let text: String } }
  @MainActor final class UILabel {
      var configurations = 0
      var cancellations = 0
      func render() { configurations += 1 }
  }
  @MainActor struct Probe {
      var reply: Replys.Reply
      var focused: Bool
      var fullText = false
      var replyTarget: String?
      static func cancelAttachments(in label: UILabel) { label.cancellations += 1 }
      final class Coordinator {
          var renderedReply: Replys.Reply?
          var renderedTarget: String?
          var renderedFullText = false
      }
      struct Context { let coordinator: Coordinator }
      #{method}
  }
  await MainActor.run {
      let label = UILabel()
      let context = Probe.Context(coordinator: Probe.Coordinator())
      var probe = Probe(reply: .init(id: 1, text: "first"), focused: false)
      probe.updateUIView(label, context: context)
      assert(label.configurations == 1)
      for index in 0..<100 {
          probe.focused = index.isMultiple(of: 2)
          probe.updateUIView(label, context: context)
      }
      assert(label.configurations == 1)
      assert(label.cancellations == 1, "focus-only updates must not cancel active emoji requests")
      probe.reply = .init(id: 1, text: "updated")
      probe.updateUIView(label, context: context)
      assert(label.configurations == 2)
      probe.fullText = true
      probe.replyTarget = "target"
      probe.updateUIView(label, context: context)
      assert(label.configurations == 3 && context.coordinator.renderedFullText)
      probe.replyTarget = "changed target"
      probe.updateUIView(label, context: context)
      assert(label.configurations == 4)
      assert(label.cancellations == 4, "each content replacement must cancel previous attachments")
  }
  print("PASS: production cache gate reuses content across 100 focus updates; changed content, mode and target reconfigure (UIKit rendering stubbed)")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: comment render reuse regression' unless status.success?
