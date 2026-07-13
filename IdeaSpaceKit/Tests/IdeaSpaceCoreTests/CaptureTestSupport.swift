import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CaptureTestSupport {
    /// Encodes a `side`×`side` PNG filled with pseudo-random noise so the
    /// source is genuinely large and PNG can't shrink it — the compressed HEIC/
    /// JPEG (downscaled + lossy) is then reliably smaller.
    static func makeLargePNG(side: Int) throws -> Data {
        let width = side
        let height = side
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = UInt8((state >> 33) & 0xFF)
            pixels[index] = value
            pixels[index + 1] = value &* 3 &+ 7
            pixels[index + 2] = value &* 5 &+ 11
            pixels[index + 3] = 255
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw TestImageError.contextFailed
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw TestImageError.encodeFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TestImageError.encodeFailed
        }
        return output as Data
    }

    /// Longest pixel edge of an encoded image, read back via ImageIO.
    static func pixelDimensions(of data: Data) -> (width: Int, height: Int)? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            return nil
        }
        return (width, height)
    }

    /// A throwaway file with the given extension containing dummy bytes,
    /// simulating a finished voice recording ready to be moved into place.
    static func makeTempRecording(ext: String = "m4a") throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "capture-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appending(path: "recording.\(ext)")
        try Data(repeating: 0xAB, count: 1_024).write(to: fileURL)
        return fileURL
    }

    enum TestImageError: Error {
        case contextFailed
        case encodeFailed
    }
}
