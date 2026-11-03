//
//  BMaskProvider.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/11/9.
//

import AVFoundation
import Foundation
import zlib
import PocketSVG
import UIKit

@MainActor
final class BMaskProvider: MaskProvider {
    let info: PlayerInfo.MaskInfo
    let videoSize: CGSize
    private var maskFrames = [MaskFrame]()
    private lazy var shapeLayer = CAShapeLayer()

    private var lastTime: TimeInterval = 0
    private var downloadTask: Task<Void, Never>?
    private var generation = 0
    private var maskData: Data?
    private var decodeTask: Task<Void, Never>?
    private var decodeGeneration = 0
    private var windowCenter: UInt32?

    init(info: PlayerInfo.MaskInfo, videoSize: CGSize) {
        self.info = info
        self.videoSize = videoSize
    }

    func start() {
        guard downloadTask == nil else { return }
        let requestedGeneration = generation
        downloadTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                try await self.download(generation: requestedGeneration)
            } catch {
                guard !Task.isCancelled, self.generation == requestedGeneration else { return }
                Logger.warn("[mask] download stopped: \(error)")
                self.stop()
            }
        }
    }

    func stop() {
        generation += 1
        downloadTask?.cancel()
        downloadTask = nil
        decodeGeneration += 1
        decodeTask?.cancel()
        decodeTask = nil
        maskData = nil
        windowCenter = nil
        maskFrames.removeAll()
        shapeLayer.path = nil
        lastTime = 0
    }

    isolated deinit {
        downloadTask?.cancel()
        decodeTask?.cancel()
    }

    private func download(generation requestedGeneration: Int) async throws {
        guard let url = info.mask_url?.addSchemeIfNeed() else { return }
        let data = try await Self.downloadData(from: url)
        try Task.checkCancellation()
        guard generation == requestedGeneration else { return }
        maskData = data
        updateWindow(at: UInt32(lastTime * 1000))
    }

    nonisolated private static func downloadData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              response.expectedContentLength <= MaskResourceLimits.downloadBytes else {
            throw MaskDecodeError.invalidData
        }
        var data = Data()
        for try await byte in bytes {
            if data.count % (64 * 1024) == 0 { try Task.checkCancellation() }
            guard data.count < MaskResourceLimits.downloadBytes else { throw MaskDecodeError.invalidData }
            data.append(byte)
        }
        return data
    }

    @MainActor
    func getMask(for time: CMTime, frame: CGRect, onGet: @escaping @MainActor @Sendable (CALayer) -> Void) {
        let time = time.seconds + 0.1
        guard time.isFinite, time >= 0, time * 1000 <= Double(UInt32.max) else { return }
        updateWindow(at: UInt32(time * 1000))
        guard time != lastTime else { return }
        lastTime = time
        let path = getLatestMaskFrame(byMiliSeconds: UInt32(time * Double(1000)))
        shapeLayer.path = path
        if path != nil {
            shapeLayer.path = path
            shapeLayer.fillColor = UIColor.white.cgColor
            shapeLayer.backgroundColor = UIColor.white.cgColor
            shapeLayer.strokeColor = UIColor.white.cgColor
            shapeLayer.backgroundColor = UIColor.clear.cgColor
            shapeLayer.frame = frame
            onGet(shapeLayer)
        }
    }

    private func getLatestMaskFrame(byMiliSeconds time: UInt32) -> CGPath? {
        guard !maskFrames.isEmpty else { return nil }
        // using bisect to find the latest. The methods returns an index to the maskFrames array
        // where every frame in the array with a smaller index will have a smaller timestamp.
        func bisectLeft(_ target: UInt32, _ min: Int = 0, _ max: Int? = nil) -> Int {
            // This implementation is modified from https://gist.github.com/joanromano/adc55ea8a2115e905c19d28fed14bc68
            precondition(min >= 0, "min must be non-negative")
            let max = max ?? maskFrames.count
            guard min < max else { return min }

            let mid = min + (max - min) / 2

            if maskFrames[mid].time < target { return bisectLeft(target, mid + 1, max) }
            else { return bisectLeft(target, min, mid) }
        }
        let idx = bisectLeft(time) - 1
        // Checking for stale mask frame. We only want the data if it's within 1 seonds.
        // This is because we are using the mask frames while they are still being generated,
        // and if the video starts playing from the middle, we need to wait for the processing to catch up
        if idx >= 0 && time - maskFrames[idx].time < 1000 {
            return maskFrames[idx].path
        } else {
            return nil
        }
    }

    private func updateWindow(at time: UInt32) {
        guard let data = maskData,
              windowCenter.map({ abs(Int64(time) - Int64($0)) >= 10_000 }) ?? true else { return }
        windowCenter = time
        decodeGeneration += 1
        let token = decodeGeneration
        decodeTask?.cancel()
        let window = Self.frameWindow(at: time)
        maskFrames.removeAll { !window.contains($0.time) }
        let size = UIScreen.main.bounds.size
        let videoSize = videoSize
        decodeTask = Task(priority: .utility) { [weak self] in
            do {
                try await NetworkMaskDecoder.shared.decode(data: data, videoSize: videoSize, size: size, window: window) { [weak self] frames in
                    guard !Task.isCancelled, let self, self.decodeGeneration == token else { return }
                    self.maskFrames = frames
                }
            } catch {
                guard !Task.isCancelled, let self, self.decodeGeneration == token else { return }
                Logger.warn("[mask] window decode stopped: \(error)")
                self.stop()
            }
        }
    }

    nonisolated static func frameWindow(at time: UInt32) -> ClosedRange<UInt32> {
        let lower = time > 10_000 ? time - 10_000 : 0
        let upper = UInt32(min(UInt64(UInt32.max), UInt64(time) + 20_000))
        return lower...upper
    }

    func needVideoOutput() -> Bool {
        return false
    }

    func setVideoOutout(ouput: AVPlayerItemVideoOutput) {}
    func preferFPS() -> Int {
        return info.fps
    }
}

extension BMaskProvider {
    fileprivate enum MaskDecodeError: Error { case invalidData }
    // Each frame owns an immutable CGPath copy; no mutable path crosses actors.
    struct MaskFrame: @unchecked Sendable {
        let time: UInt32
        let path: CGPath

        init(time: UInt32, path: CGPath) {
            self.time = time
            self.path = path.copy()!
        }
    }

    struct SegmentData {
        let time: UInt32
        let offset: UInt32
    }

    struct WebMaskInfoHeader {
        var tag: UInt8
        var tag1: UInt8
        var tag2: UInt8
        var tag3: UInt8

        var version: UInt32
        var checkcode: UInt8
        var segments: UInt32

        nonisolated static func decode(data: Data) throws -> WebMaskInfoHeader {
            guard data.count >= 16 else { throw MaskDecodeError.invalidData }
            return WebMaskInfoHeader(tag: data[0], tag1: data[1], tag2: data[2], tag3: data[3],
                                     version: data[4..<8].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian },
                                     checkcode: data[8],
                                     segments: data[12..<16].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
        }
    }
}

private enum MaskResourceLimits {
    static let downloadBytes = 64 * 1024 * 1024
    static let segmentBytes = 16 * 1024 * 1024
    static let svgBytes = 256 * 1024
    static let segmentFrames = 12_000
    static let windowFrames = 1_800

    nonisolated static func inflateSegment(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, MAX_WBITS + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw BMaskProvider.MaskDecodeError.invalidData
        }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var result = Data()
            var chunk = [UInt8](repeating: 0, count: 32 * 1024)
            var status = Z_OK
            repeat {
                try Task.checkCancellation()
                let produced = chunk.withUnsafeMutableBytes { output -> Int in
                    stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(output.count)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return output.count - Int(stream.avail_out)
                }
                guard status == Z_OK || status == Z_STREAM_END,
                      produced <= segmentBytes - result.count else { throw BMaskProvider.MaskDecodeError.invalidData }
                result.append(contentsOf: chunk.prefix(produced))
                guard status == Z_STREAM_END || produced > 0 else { throw BMaskProvider.MaskDecodeError.invalidData }
            } while status != Z_STREAM_END
            guard stream.avail_in == 0 else { throw BMaskProvider.MaskDecodeError.invalidData }
            return result
        }
    }
}

private actor NetworkMaskDecoder {
    static let shared = NetworkMaskDecoder()

    func decode(data: Data, videoSize: CGSize, size: CGSize,
        window: ClosedRange<UInt32>,
        onFrames: @MainActor @Sendable ([BMaskProvider.MaskFrame]) -> Void) async throws {
        var lastTime: UInt32?
        guard data.count >= 16, data.count <= MaskResourceLimits.downloadBytes else { throw BMaskProvider.MaskDecodeError.invalidData }
        let header = try BMaskProvider.WebMaskInfoHeader.decode(data: data.prefix(16))
        let segments = header.segments
        guard Int(segments) <= (data.count - 16) / 16 else { throw BMaskProvider.MaskDecodeError.invalidData }
        var segmentsData = [BMaskProvider.SegmentData]()
        for index in 0..<Int(segments) {
            let buffer = data.subdata(in: 16 + index * 16..<32 + index * 16)
            let start = buffer[0..<4].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) })
            let end = buffer[8..<12].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) })
            if start == 0 && end == 0 {
                let time = buffer[4..<8].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                let offset = buffer[12..<16].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                segmentsData.append(BMaskProvider.SegmentData(time: time, offset: offset))
            }
        }
        let num = segmentsData.count
        var length: UInt32 = 0

        let videoSize = CGSize.aspectFit(aspectRatio: videoSize, boundingSize: size)
        let x = (size.width - videoSize.width) / 2.0
        let y = (size.height - videoSize.height) / 2.0

        var paddingPaths = [UIBezierPath]()
        if x > 0 {
            paddingPaths.append(UIBezierPath(rect: CGRect(x: 0, y: 0, width: x, height: size.height)))
            paddingPaths.append(UIBezierPath(rect: CGRect(x: size.width - x, y: 0, width: x, height: size.height)))
        } else if y > 0 {
            paddingPaths.append(UIBezierPath(rect: CGRect(x: 0, y: 0, width: size.width, height: y)))
            paddingPaths.append(UIBezierPath(rect: CGRect(x: 0, y: size.height - y, width: size.width, height: y)))
        }

        var windowFrames = [BMaskProvider.MaskFrame]()
        for i in 0..<num {
            if Task.isCancelled { return }
            let seg = segmentsData[i]
            if i < num - 1 {
                guard segmentsData[i + 1].offset >= seg.offset else { throw BMaskProvider.MaskDecodeError.invalidData }
                length = segmentsData[i + 1].offset - seg.offset
            } else {
                guard data.count <= Int(UInt32.max), Int(seg.offset) <= data.count else { throw BMaskProvider.MaskDecodeError.invalidData }
                length = UInt32(data.count) - seg.offset
            }

            guard Int(seg.offset) >= 16 + Int(segments) * 16,
                  Int(seg.offset) <= data.count,
                  Int(length) <= data.count - Int(seg.offset) else { throw BMaskProvider.MaskDecodeError.invalidData }
            if seg.time > window.upperBound || (i + 1 < num && segmentsData[i + 1].time < window.lowerBound) { continue }
            let buffer2 = try MaskResourceLimits.inflateSegment(data.subdata(in: Int(seg.offset)..<Int(seg.offset) + Int(length)))
            var frameCount = 0
            var cursor = 0
            defer { SVGBezierPath.resetCache() }
            try autoreleasepool {
                while cursor < buffer2.count {
                    if Task.isCancelled { return }
                    frameCount += 1
                    guard frameCount <= MaskResourceLimits.segmentFrames else { throw BMaskProvider.MaskDecodeError.invalidData }
                    guard buffer2.count - cursor >= 12 else { throw BMaskProvider.MaskDecodeError.invalidData }
                    let offset = buffer2[cursor..<cursor + 4].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                    let time = buffer2[cursor + 8..<cursor + 12].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                    guard Int(offset) <= buffer2.count - cursor - 12,
                          Int(offset) <= MaskResourceLimits.svgBytes * 2 else { throw BMaskProvider.MaskDecodeError.invalidData }

                    defer {
                        cursor += 12 + Int(offset)
                    }
                    if time == lastTime {
                        continue
                    }
                    lastTime = time
                    guard window.contains(time) else { continue }
                    let b64Data = buffer2[cursor + 12..<cursor + 12 + Int(offset)]
                    guard let encodedString = String(data: b64Data, encoding: .utf8) else { throw BMaskProvider.MaskDecodeError.invalidData }
                    var b64String = encodedString.replacingOccurrences(of: "\n", with: "")
                    b64String = String(b64String.components(separatedBy: ";base64,").last ?? b64String)
                    guard let newb64Data = Data(base64Encoded: b64String),
                          newb64Data.count <= MaskResourceLimits.svgBytes,
                          let decodedString = String(data: newb64Data, encoding: .utf8) else { throw BMaskProvider.MaskDecodeError.invalidData }

                    let paths = SVGBezierPath.paths(fromSVGString: decodedString)

                    let mergedPath = paths.first ?? UIBezierPath(rect: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                    for path in paths.dropFirst() {
                        mergedPath.append(path)
                    }

                    guard mergedPath.bounds.width.isFinite, mergedPath.bounds.height.isFinite,
                          mergedPath.bounds.width > 0, mergedPath.bounds.height > 0 else {
                        throw BMaskProvider.MaskDecodeError.invalidData
                    }

                    let coordTransform = CGAffineTransform(translationX: x, y: y).scaledBy(x: videoSize.width / mergedPath.bounds.width, y: videoSize.height / mergedPath.bounds.height)
                    let finalTransform = coordTransform.scaledBy(x: 1, y: -1).translatedBy(x: 0, y: 0 - mergedPath.bounds.height - mergedPath.bounds.origin.y)
                    mergedPath.apply(finalTransform)
                    paddingPaths.forEach { mergedPath.append($0) }
                    let reversedPath = mergedPath.reversing()
                    guard windowFrames.count < MaskResourceLimits.windowFrames else { throw BMaskProvider.MaskDecodeError.invalidData }
                    windowFrames.append(BMaskProvider.MaskFrame(time: time, path: reversedPath.cgPath))
                }
            }
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        await onFrames(windowFrames.sorted { $0.time < $1.time })
    }

}

extension CGSize {
    static func aspectFit(aspectRatio: CGSize, boundingSize: CGSize) -> CGSize {
        var boundingSize = boundingSize
        let mW = boundingSize.width / aspectRatio.width
        let mH = boundingSize.height / aspectRatio.height

        if mH < mW {
            boundingSize.width = boundingSize.height / aspectRatio.height * aspectRatio.width
        } else if mW < mH {
            boundingSize.height = boundingSize.width / aspectRatio.width * aspectRatio.height
        }

        return boundingSize
    }
}
