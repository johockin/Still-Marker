import AppKit
import CoreText
import ImageIO

public enum ContactSheetPaper: CaseIterable, Sendable {
    case letter, a4
    public var size: CGSize {
        switch self {
        case .letter: return CGSize(width: 792, height: 612)
        case .a4: return CGSize(width: 841.8898, height: 595.2756)
        }
    }
}

public enum ContactSheetError: Error {
    case noFrames, invalidMetadata, imageUnavailable, renderingFailed, sheetTooLarge
}

/// Pass picks or all frames in the desired order. Thumbnails are never used for export.
public enum ContactSheet {
    public enum Format: Sendable { case pdf, png }

    struct Layout {
        let size: CGSize
        let columns: Int
        let imageSize: CGSize
        let rowsPerPage: Int
        let count: Int
        var capacity: Int { columns * rowsPerPage }
        var pageCount: Int { (count + capacity - 1) / capacity }
        var rowHeight: CGFloat { imageSize.height + 24 }
        var pngHeight: Int {
            Int(ceil((84 + CGFloat((count + columns - 1) / columns) * rowHeight + 24) * 6000 / size.width))
        }
        init(count: Int, aspect: CGFloat, paper: ContactSheetPaper) throws {
            guard count > 0 else { throw ContactSheetError.noFrames }
            guard aspect.isFinite, aspect > 0 else { throw ContactSheetError.invalidMetadata }
            self.count = count
            size = paper.size
            columns = count <= 20 ? 4 : count <= 40 ? 5 : 6
            let width = (size.width - 72 - CGFloat(columns - 1) * 12) / CGFloat(columns)
            // Very tall footage fits at least one complete row without cropping.
            let height = min(width / aspect, size.height - 132)
            imageSize = CGSize(width: height * aspect, height: height)
            rowsPerPage = max(1, Int((size.height - 108) / (height + 24)))
        }
        func imageRect(_ index: Int, height: CGFloat) -> CGRect {
            let slotWidth = (size.width - 72 - CGFloat(columns - 1) * 12) / CGFloat(columns)
            return CGRect(x: 36 + CGFloat(index % columns) * (slotWidth + 12),
                          y: height - 84 - CGFloat(index / columns) * rowHeight - imageSize.height,
                          width: imageSize.width, height: imageSize.height)
        }
    }

    /// Writes atomically after a successful render. PDF type and rules remain vector;
    /// stills are sampled at 300 dpi. PNG is a single continuous sheet, 6000 px wide.
    public static func export(videoURL: URL, frames: [Frame], duration: Double,
                              paper: ContactSheetPaper = .letter, format: Format,
                              to destination: URL, processor: any VideoProcessing,
                              date: Date = Date()) async throws {
        guard !frames.isEmpty else { throw ContactSheetError.noFrames }
        guard duration.isFinite, duration >= 0,
              frames.allSatisfy({ $0.timestamp.isFinite && $0.timestamp >= 0 }) else {
            throw ContactSheetError.invalidMetadata
        }
        try Task.checkCancellation()
        let first = try await source(frames[0], videoURL, processor)
        let layout = try Layout(count: frames.count, aspect: CGFloat(first.width) / CGFloat(first.height), paper: paper)
        let data = NSMutableData()
        let context: CGContext
        let height: CGFloat
        let scale: CGFloat
        switch format {
        case .pdf:
            var bounds = CGRect(origin: .zero, size: paper.size)
            guard let consumer = CGDataConsumer(data: data),
                  let pdf = CGContext(consumer: consumer, mediaBox: &bounds, nil) else {
                throw ContactSheetError.renderingFailed
            }
            context = pdf; height = paper.size.height; scale = 300 / 72
        case .png:
            // Bound bitmap memory (RGBA) to 512 MiB; larger sets remain exportable as PDF.
            guard layout.pngHeight <= 512 * 1024 * 1024 / (6000 * 4) else { throw ContactSheetError.sheetTooLarge }
            guard let bitmap = CGContext(data: nil, width: 6000, height: layout.pngHeight,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ContactSheetError.renderingFailed }
            context = bitmap; scale = 6000 / paper.size.width
            height = CGFloat(layout.pngHeight) / scale
            context.scaleBy(x: scale, y: scale)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let metadata = "Duration \(Frame.formatTimestamp(duration))  ·  \(formatter.string(from: date))"
        for (index, frame) in frames.enumerated() {
            try Task.checkCancellation()
            let cell = format == .pdf ? index % layout.capacity : index
            if cell == 0 {
                if format == .pdf { context.beginPDFPage(nil) }
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: paper.size.width, height: height))
                text(videoURL.lastPathComponent, at: CGPoint(x: 36, y: height - 40),
                     width: paper.size.width - 72, size: 14, context: context)
                text(metadata, at: CGPoint(x: 36, y: height - 57),
                     width: paper.size.width - 72, size: 9, context: context)
                context.setStrokeColor(CGColor(gray: 0.75, alpha: 1))
                context.setLineWidth(0.4)
                context.move(to: CGPoint(x: 36, y: height - 68))
                context.addLine(to: CGPoint(x: paper.size.width - 36, y: height - 68))
                context.strokePath()
            }
            let image = index == 0 ? first : try await source(frame, videoURL, processor)
            let rect = layout.imageRect(cell, height: height)
            guard let sampled = ImageUtilities.resizeCGImage(image,
                maxSize: CGSize(width: rect.width * scale, height: rect.height * scale)) else {
                throw ContactSheetError.imageUnavailable
            }
            // Aspect-fit also protects unusual sources whose dimensions change midstream.
            let fit = min(rect.width / CGFloat(sampled.width), rect.height / CGFloat(sampled.height))
            let fitted = CGSize(width: CGFloat(sampled.width) * fit, height: CGFloat(sampled.height) * fit)
            context.interpolationQuality = .high
            context.draw(sampled, in: CGRect(x: rect.minX, y: rect.maxY - fitted.height, width: fitted.width, height: fitted.height))
            text(frame.formattedTimestamp, at: CGPoint(x: rect.minX, y: rect.minY - 13),
                 width: rect.width, size: 8, context: context)
            if format == .pdf && (cell == layout.capacity - 1 || index == frames.count - 1) { context.endPDFPage() }
        }
        if format == .pdf { context.closePDF() }
        else {
            guard let image = context.makeImage(), let encoded = ImageUtilities.encodeImageData(cgImage: image, format: .png) else {
                throw ContactSheetError.renderingFailed
            }
            data.append(encoded)
        }
        try Task.checkCancellation()
        try (data as Data).write(to: destination, options: .atomic)
    }

    private static func source(_ frame: Frame, _ url: URL, _ processor: any VideoProcessing) async throws -> CGImage {
        let image = try await processor.extractSingleFrame(from: url, at: frame.timestamp)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ContactSheetError.imageUnavailable }
        return cg
    }

    private static func text(_ string: String, at point: CGPoint, width: CGFloat, size: CGFloat, context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.2, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let fitted = CTLineCreateTruncatedLine(line, Double(width), .middle, token) ?? line
        context.textMatrix = .identity
        context.textPosition = point
        CTLineDraw(fitted, context)
    }
}
