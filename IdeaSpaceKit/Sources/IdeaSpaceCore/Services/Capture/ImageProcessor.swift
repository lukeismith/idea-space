import Foundation
import ImageIO
import UniformTypeIdentifiers

// Cross-platform image compression via ImageIO ONLY (CGImageSource /
// CGImageDestination) so the core module builds and tests on macOS without
// UIKit. Downscale to a bounded longest edge, then recompress lossily to HEIC
// when the platform ships an encoder, otherwise JPEG (design §2.4).
public enum ImageProcessor {
    /// Longest edge of the stored photo.
    public static let maxPixelSize = 2048
    /// Lossy quality for both HEIC and JPEG.
    public static let compressionQuality = 0.8

    public enum ProcessingError: Error, Equatable {
        case decodeFailed
        case encodeFailed
    }

    public static func compress(
        _ imageData: Data,
        maxPixelSize: Int = ImageProcessor.maxPixelSize,
        quality: Double = ImageProcessor.compressionQuality
    ) throws -> Data {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw ProcessingError.decodeFailed
        }
        // ThumbnailFromImageAlways forces a resample from the full image (never
        // an embedded thumbnail); MaxPixelSize caps the longest edge but never
        // upscales; WithTransform bakes in EXIF orientation.
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, 0, thumbnailOptions as CFDictionary
        ) else {
            throw ProcessingError.decodeFailed
        }

        let type = preferredType
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, type.identifier as CFString, 1, nil
        ) else {
            throw ProcessingError.encodeFailed
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ProcessingError.encodeFailed
        }
        return output as Data
    }

    /// HEIC when the platform can encode it, JPEG otherwise.
    static var preferredType: UTType {
        heicEncodingAvailable ? .heic : .jpeg
    }

    static var heicEncodingAvailable: Bool {
        guard let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] else {
            return false
        }
        return identifiers.contains(UTType.heic.identifier)
    }
}
