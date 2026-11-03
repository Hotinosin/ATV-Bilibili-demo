require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/View/CommentListView.swift")
detail = File.read("#{root}/BilibiliLive/Component/Video/ReplyDetailViewController.swift")
request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
models = request[/struct Replys:.*?(?=struct BangumiSeasonInfo:)/m]
rows = detail[/private struct FullReplyRow:.*?(?=struct CachedRemoteImage:)/m]
abort 'FAIL: production models/rows missing' unless models && rows
abort 'FAIL: whole-cell bridge remains' if source.include?('CompactReplyCell')
abort 'FAIL: plain-text height estimate remains' if rows.include?('boundingRect') || rows.include?('.frame(height: height)')
['struct CommentCard: View', 'struct CommentRichText: UIViewRepresentable', 'if #available(tvOS 26.0, *)', '.glassEffect(.clear, in: shape)', '.regularMaterial', '.frame(height: 80)', 'downsampleSize: CGSize(width: 52, height: 52)', '.allowsHitTesting(false)', '.accessibilityValue(', '.accessibilityIdentifier(', 'reply.createAttributedString(displayView: label)', 'width: 36, height: 36', 'label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))', 'label.attributedText = nil'].each do |text|
  abort "FAIL: missing contract #{text}" unless source.include?(text)
end
abort 'FAIL: full-row focus/AX lost' unless rows.include?('.accessibilityLabel(') && rows.include?('.scaleEffect(focused ? prominentFocusScale : 1)')
abort 'FAIL: replacement/teardown must cancel emoji attachments' unless source.include?('Self.cancelAttachments(in: label)') && source.include?("cancelAttachments(in: label)\n        label.attributedText = nil") && source.include?('(value as? NSTextAttachment)?.kf.cancelDownloadTask()')
swift = <<~SWIFT
  import UIKit
  import SwiftUI
  let prominentFocusScale: CGFloat = 1.08
  let normailSornerRadius: CGFloat = 16
  @MainActor struct AttachmentCancellation { func cancelDownloadTask() {} }
  extension NSTextAttachment { var kf: AttachmentCancellation { AttachmentCancellation() } }
  #{models}
  extension DateFormatter { static func stringFor(timestamp: Int?) -> String? { timestamp.map(String.init) } }
  extension Replys.Reply {
      @MainActor func createAttributedString(displayView: UIView) -> NSAttributedString? {
          let text = NSMutableAttributedString(string: content.message)
          let attachment = NSTextAttachment()
          text.append(NSAttributedString(attachment: attachment))
          return text
      }
  }
  struct CachedRemoteImage: UIViewRepresentable {
      let url: URL?
      var downsampleSize: CGSize?
      var contentMode: UIView.ContentMode = .scaleAspectFit
      func makeUIView(context: Context) -> UIImageView { UIImageView() }
      func updateUIView(_ view: UIImageView, context: Context) {}
  }
  #{source.sub("import Kingfisher\n", '')}
  #{rows}
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-comment-presentation-') do |dir|
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, 'xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
                                 '-sdk', sdk.strip, '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', "#{dir}/cache",
                                 '-c', '-o', "#{dir}/check.o", '-', stdin_data: swift)
  abort output unless status.success?
end
puts 'PASS: production comment views, UILabel rendering/measurement and full rows compile under Swift 6 (network/image renderer boundary stubbed)'
puts 'PASS: static 80-point, glass/material, focus/AX, actual attributed-label sizing and attachment reservation contracts'
puts 'NOTE: no app build or simulator; actual text layout, emoji arrival, focus and memory remain unmeasured'
