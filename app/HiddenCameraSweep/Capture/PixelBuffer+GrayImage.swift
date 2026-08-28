import CoreVideo
import Foundation
import SweepCore

extension GrayImage {
    /// Copies the luminance plane of a 4:2:0 camera buffer.
    ///
    /// The capture session is configured for a bi-planar YCbCr format precisely
    /// so this step is a copy and not a colour conversion — plane 0 already is
    /// the luminance the whole pipeline works in.
    ///
    /// `downsampleFactor` averages each cell rather than sampling one pixel
    /// from it. Nearest-neighbour would be faster and wrong: a glint is often a
    /// two-pixel core, and dropping pixels discards exactly the thing being
    /// hunted roughly three times in four.
    init?(luminanceOf pixelBuffer: CVPixelBuffer, downsampleFactor: Int = 2) {
        guard CVPixelBufferGetPlaneCount(pixelBuffer) > 0 else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let sourceWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let sourceHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)

        let factor = max(1, downsampleFactor)
        let width = sourceWidth / factor
        let height = sourceHeight / factor
        guard width > 0, height > 0 else { return nil }

        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var pixels = [Float](repeating: 0, count: width * height)
        let inverse = Float(1) / Float(255 * factor * factor)

        for y in 0..<height {
            for x in 0..<width {
                var total = 0
                for dy in 0..<factor {
                    let row = bytes + (y * factor + dy) * stride
                    for dx in 0..<factor {
                        total += Int(row[x * factor + dx])
                    }
                }
                pixels[y * width + x] = Float(total) * inverse
            }
        }

        self.init(width: width, height: height, pixels: pixels)
    }
}
