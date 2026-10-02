//
//  BMaskProvider.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/11/9.
//

import Alamofire
import AVFoundation
import Foundation
import Gzip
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

    init(info: PlayerInfo.MaskInfo, videoSize: CGSize) {
        self.info = info
        self.videoSize = videoSize
    }

    func start() {
        guard downloadTask == nil else { return }
        let requestedGeneration = generation
        downloadTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            try? await self.download(generation: requestedGeneration)
        }
    }

    func stop() {
        generation += 1
        downloadTask?.cancel()
        downloadTask = nil
        maskFrames.removeAll()
        shapeLayer.path = nil
        lastTime = 0
    }

    isolated deinit {
        downloadTask?.cancel()
    }

    private func download(generation requestedGeneration: Int) async throws {
        guard let url = info.mask_url?.addSchemeIfNeed() else { return }
        let data = try await AF.request(url).serializingData().value
        try Task.checkCancellation()
        guard generation == requestedGeneration else { return }
        let size = UIScreen.main.bounds.size
        try await NetworkMaskDecoder.shared.decode(data: data, videoSize: videoSize, size: size) { [weak self] frames in
            guard !Task.isCancelled, let self, self.generation == requestedGeneration else { return }
            self.appendMaskFrames(frames)
        }
        try Task.checkCancellation()
        guard generation == requestedGeneration else { return }
        sortMaskFrames()
    }

    @MainActor
    func getMask(for time: CMTime, frame: CGRect, onGet: @escaping @MainActor @Sendable (CALayer) -> Void) {
        let time = time.seconds + 0.1
        guard time.isFinite, time >= 0, time * 1000 <= Double(UInt32.max) else { return }
        guard time != lastTime else { return }
        lastTime = time
        let path = getLatestMaskFrame(byMiliSeconds: UInt32(time * Double(1000)))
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

    private func appendMaskFrames(_ frames: [MaskFrame]) {
        guard !frames.isEmpty else { return }
        guard !Task.isCancelled else { return }
        maskFrames.append(contentsOf: frames)
    }

    private func sortMaskFrames() {
        maskFrames.sort(by: { $0.time < $1.time })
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

private actor NetworkMaskDecoder {
    static let shared = NetworkMaskDecoder()

    func decode(data: Data, videoSize: CGSize, size: CGSize,
        onFrames: @MainActor @Sendable ([BMaskProvider.MaskFrame]) -> Void) async throws {
        var lastTime: UInt32?
        guard data.count >= 16 else { throw BMaskProvider.MaskDecodeError.invalidData }
        let header = try BMaskProvider.WebMaskInfoHeader.decode(data: data.prefix(16))
        let segments = header.segments
        var segmentsData = [BMaskProvider.SegmentData]()
        var buffer = data
        for _ in 0..<segments {
            guard buffer.count >= 32 else { throw BMaskProvider.MaskDecodeError.invalidData }
            buffer = buffer.subdata(in: 16..<buffer.count)
            let start = buffer[0..<4].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) })
            let end = buffer[8..<12].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) })
            if start == 0 && end == 0 {
                let time = buffer[4..<8].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                let offset = buffer[12..<16].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                segmentsData.append(BMaskProvider.SegmentData(time: time, offset: offset))
            }
        }
        guard buffer.count >= 16 else { throw BMaskProvider.MaskDecodeError.invalidData }
        buffer = buffer.subdata(in: 16..<buffer.count)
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

            guard Int(length) <= buffer.count else { throw BMaskProvider.MaskDecodeError.invalidData }

            var buffer2 = buffer.subdata(in: 0..<Data.Index(length))
            buffer = buffer.subdata(in: Int(length)..<buffer.count)
            buffer2 = try buffer2.gunzipped()
            var segmentFrames = [BMaskProvider.MaskFrame]()
            try autoreleasepool {
                while buffer2.count > 0 {
                    if Task.isCancelled { return }
                    guard buffer2.count >= 12 else { throw BMaskProvider.MaskDecodeError.invalidData }
                    let offset = buffer2[0..<4].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                    let time = buffer2[8..<12].withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }).bigEndian
                    guard Int(offset) <= buffer2.count - 12 else { throw BMaskProvider.MaskDecodeError.invalidData }

                    defer {
                        buffer2 = buffer2.subdata(in: 12 + Int(offset)..<buffer2.count)
                    }
                    if time == lastTime {
                        continue
                    }
                    lastTime = time
                    let b64Data = buffer2[12..<12 + Int(offset)]
                    guard let encodedString = String(data: b64Data, encoding: .utf8) else { throw BMaskProvider.MaskDecodeError.invalidData }
                    var b64String = encodedString.replacingOccurrences(of: "\n", with: "")
                    b64String = String(b64String.components(separatedBy: ";base64,").last ?? b64String)
                    guard let newb64Data = Data(base64Encoded: b64String),
                          let decodedString = String(data: newb64Data, encoding: .utf8) else { throw BMaskProvider.MaskDecodeError.invalidData }

                    let paths = SVGBezierPath.paths(fromSVGString: decodedString)

                    let mergedPath = paths.first ?? UIBezierPath(rect: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                    for path in paths.dropFirst() {
                        mergedPath.append(path)
                    }

                    let coordTransform = CGAffineTransform(translationX: x, y: y).scaledBy(x: videoSize.width / mergedPath.bounds.width, y: videoSize.height / mergedPath.bounds.height)
                    let finalTransform = coordTransform.scaledBy(x: 1, y: -1).translatedBy(x: 0, y: 0 - mergedPath.bounds.height - mergedPath.bounds.origin.y)
                    mergedPath.apply(finalTransform)
                    paddingPaths.forEach { mergedPath.append($0) }
                    let reversedPath = mergedPath.reversing()
                    segmentFrames.append(BMaskProvider.MaskFrame(time: time, path: reversedPath.cgPath))
                }
            }
            SVGBezierPath.resetCache()
            try Task.checkCancellation()
            await onFrames(segmentFrames)
        }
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
