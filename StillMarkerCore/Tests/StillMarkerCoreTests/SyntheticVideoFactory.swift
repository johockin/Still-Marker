@testable import StillMarkerCore

import AVFoundation
import CoreVideo
import Foundation

final class SyntheticVideoFactory {
    let directory: URL
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("StillMarkerTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
    func makeVideo(width: Int = 640, height: Int = 360, duration: Double = 2.5,
                   rotated: Bool = false, fileExtension: String = "mp4") async throws -> URL {
        let url = directory.appendingPathComponent("\(UUID()).\(fileExtension)")
        let writer = try AVAssetWriter(outputURL: url, fileType: fileExtension == "mov" ? .mov : .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        if rotated { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? VideoProcessingError.frameExtractionFailed("Writer start") }
        writer.startSession(atSourceTime: .zero)
        let fps: Int32 = 12
        for index in 0..<Int(duration * Double(fps)) {
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else { throw writer.error ?? VideoProcessingError.frameExtractionFailed("Writer stopped") }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            var optional: CVPixelBuffer?
            guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, nil, &optional) == kCVReturnSuccess,
                  let pixel = optional else { throw VideoProcessingError.frameExtractionFailed("Pixel buffer") }
            CVPixelBufferLockBaseAddress(pixel, [])
            if let address = CVPixelBufferGetBaseAddress(pixel) {
                memset(address, Int32(40 + index % 180), CVPixelBufferGetBytesPerRow(pixel) * height)
            }
            CVPixelBufferUnlockBaseAddress(pixel, [])
            guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
                throw writer.error ?? VideoProcessingError.frameExtractionFailed("Append")
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? VideoProcessingError.frameExtractionFailed("Writer finish") }
        return url
    }
    func makeTruncatedVideo() async throws -> URL {
        let original = try await makeVideo()
        let url = directory.appendingPathComponent("truncated.mp4")
        let data = try Data(contentsOf: original)
        try Data(data.prefix(min(64, data.count))).write(to: url)
        return url
    }
    func makeCorruptVideo() throws -> URL {
        let url = directory.appendingPathComponent("corrupt.mp4")
        try Data("not a video".utf8).write(to: url)
        return url
    }
}
