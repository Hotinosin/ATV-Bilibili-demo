require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift")
bridge = source[source.index('extension KingfisherManager {')..]
token = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/final class RequestCancellation:.*?\n}\n/m]
abort 'FAIL: image bridge or cancellation source missing' unless bridge && token

swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{token}
  enum KingfisherError: Error { case failed, cancelled }
  struct Image { let data: Data; func pngData() -> Data? { data } }
  struct RetrieveImageResult { let image: Image }
  struct ImageResource { let downloadURL: URL }
  struct DownsamplingImageProcessor { let size: CGSize }
  enum Option { case onlyLoadFirstFrame, processor(DownsamplingImageProcessor) }
  @MainActor struct DownloadTask {
      let action: () -> Void
      func cancel() { action() }
  }
  @MainActor final class KingfisherManager {
      var fail = false
      var suspend = false
      var starts = 0
      var cancellations = 0
      func retrieveImage(with: ImageResource, options: [Option],
                         completion: @escaping (Result<RetrieveImageResult, KingfisherError>) -> Void) -> DownloadTask? {
          starts += 1
          if !suspend {
              completion(fail ? .failure(.failed) : .success(.init(image: .init(data: Data([1, 2, 3])))))
          }
          return DownloadTask { self.cancellations += 1; completion(.failure(.cancelled)) }
      }
  }
  #{bridge}
  let manager = KingfisherManager()
  let url = URL(string: "https://example.com/image")!
  let size = CGSize(width: 320, height: 180)
  let data = try await manager.retrievePNGData(url: url, size: size)
  assert(data == Data([1, 2, 3]))
  manager.fail = true
  do { _ = try await manager.retrievePNGData(url: url, size: size); assertionFailure() }
  catch KingfisherError.failed {} catch { assertionFailure("Unexpected error") }
  manager.suspend = true
  let task = Task { try await manager.retrievePNGData(url: url, size: size) }
  while manager.starts < 3 { await Task.yield() }
  task.cancel()
  do { _ = try await task.value; assertionFailure() }
  catch is CancellationError {} catch { assertionFailure("Cancellation not propagated") }
  assert(manager.cancellations == 1)
  let beforeStart = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await manager.retrievePNGData(url: url, size: size)
  }
  do { _ = try await beforeStart.value; assertionFailure() }
  catch is CancellationError {} catch { assertionFailure() }
  assert(manager.starts == 3)
  print("PASS: actual Swift 6 image bridge, synchronous success/failure and cancellation before/after start")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: image concurrency regression' unless status.success?
