import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ArtworkError: Error, Equatable { case tooLarge, unknownFormat, damaged, tooManyPixels }

public struct ArtworkFacts: Sendable, Equatable {
    public let type: UTType
    public let width: Int
    public let height: Int
    public init(type: UTType, width: Int, height: Int) { (self.type, self.width, self.height) = (type, width, height) }
}

/// Looks at a picture from a tag, a folder or a server before anything decodes it.
public enum ArtworkCheck {
    public static let maxBytes = 30 << 20
    public static let maxPixels = 64_000_000
    public static let maxSide = 12_000

    /// Reads only the header. Formats that can carry scripts or other files, such as SVG and PDF, are refused.
    public static func facts(_ data: Data) throws(ArtworkError) -> ArtworkFacts {
        guard data.count <= maxBytes else { throw .tooLarge }
        guard let type = format(data) else { throw .unknownFormat }
        let options = [kCGImageSourceShouldCache: false, kCGImageSourceTypeIdentifierHint: type.identifier] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetType(source) as String? == type.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw .damaged }
        guard width <= maxSide, height <= maxSide, width * height <= maxPixels else { throw .tooManyPixels }
        return ArtworkFacts(type: type, width: width, height: height)
    }

    /// The first picture at no more than `side` pixels, after the check.
    public static func image(_ data: Data, side: Int) throws(ArtworkError) -> CGImage {
        let facts = try facts(data)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(1, side)] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceTypeIdentifierHint: facts.type.identifier] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw .damaged }
        return image
    }

    /// The format by its first bytes. The name of a file and what a server claims do not count.
    private static func format(_ data: Data) -> UTType? {
        let head = [UInt8](data.prefix(12))
        guard head.count == 12 else { return nil }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if head.starts(with: Array("GIF8".utf8)) { return .gif }
        if head.starts(with: Array("RIFF".utf8)), head[8...].elementsEqual(Array("WEBP".utf8)) { return .webP }
        if head[4...].elementsEqual(Array("ftypheic".utf8)) { return .heic }
        return nil
    }
}
