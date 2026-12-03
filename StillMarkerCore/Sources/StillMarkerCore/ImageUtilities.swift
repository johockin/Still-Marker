import AppKit
import CoreGraphics
import ImageIO

public enum ImageUtilities {
    public static func resizeCGImage(_ image: CGImage, maxSize: CGSize) -> CGImage? {
        guard maxSize.width.isFinite, maxSize.height.isFinite,
              maxSize.width >= 1, maxSize.height >= 1, image.width > 0, image.height > 0 else { return nil }
        let scale = min(1, maxSize.width / CGFloat(image.width), maxSize.height / CGFloat(image.height))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded(.down)))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded(.down)))
        func context(in space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        // Indexed, CMYK and gray spaces cannot back this RGBA bitmap layout.
        let sourceContext = image.colorSpace.flatMap { $0.model == .rgb ? context(in: $0) : nil }
        guard let bitmap = sourceContext ?? CGColorSpace(name: CGColorSpace.sRGB).flatMap({ context(in: $0) }) else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bitmap.makeImage()
    }

    public static func encodeImageData(cgImage: CGImage, format: ExportFormat,
                                       jpegQuality: Double = 1.0, provenance: StillProvenance? = nil) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.contentType.identifier as CFString, 1, nil) else { return nil }
        let quality = jpegQuality.isFinite ? min(1, max(0, jpegQuality)) : 1
        var properties: [CFString: Any] = [:]
        if format == .jpeg { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        // Encode the original CGImage directly; do not redraw or normalize its profile.
        if let provenance {
            guard let metadata = provenance.imageMetadata() else { return nil }
            CGImageDestinationAddImageAndMetadata(destination, cgImage, metadata, properties as CFDictionary)
        } else {
            CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
    public static func encodeImageData(nsImage: NSImage, format: ExportFormat,
                                       jpegQuality: Double = 1.0, provenance: StillProvenance? = nil) -> Data? {
        guard let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return encodeImageData(cgImage: cgImage, format: format, jpegQuality: jpegQuality, provenance: provenance)
    }
    public static func nsImage(from cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

public extension NSImage {
    var isValid: Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 && !representations.isEmpty
    }
    func resizedToFit(maxSize: CGSize) -> NSImage {
        guard let source = cgImage(forProposedRect: nil, context: nil, hints: nil),
              let resized = ImageUtilities.resizeCGImage(source, maxSize: maxSize) else { return NSImage(size: .zero) }
        return ImageUtilities.nsImage(from: resized)
    }
    func jpegData(compressionQuality: CGFloat = 0.8) -> Data? {
        ImageUtilities.encodeImageData(nsImage: self, format: .jpeg, jpegQuality: Double(compressionQuality))
    }
}
