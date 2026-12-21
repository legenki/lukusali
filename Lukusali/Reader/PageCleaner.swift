import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// Cleans page images with Core Image. Safe to call from any thread.
nonisolated enum PageCleaner {
    /// No working colour space: the matrix works on the image's own encoded values, which the paper estimate measured.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    /// The colour space to draw and encode in; device RGB when the image is not RGB (grayscale).
    private static func rgbSpace(of image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb { return space }
        return CGColorSpaceCreateDeviceRGB()
    }

    /// The cleaned page, or the page itself when cleanup is off or Core Image fails.
    static func clean(_ image: CGImage, _ settings: PageCleanupSettings) -> CGImage {
        guard settings.isActive, let paper = paperColor(of: image) else { return image }
        var input = CIImage(cgImage: image)
        var gains = PageCleanupMath.whiteningGains(paper: paper)
        if settings.mode == .blackAndWhite {
            let mono = CIFilter.colorControls()
            mono.inputImage = input
            mono.saturation = Float(1 - min(max(settings.strength, 0), 1))
            guard let gray = mono.outputImage else { return image }
            input = gray
            gains = SIMD3(repeating: 1 / max(PageCleanupMath.luminance(paper), PageCleanupMath.darkestPaper))
        }
        let scaled = PageCleanupMath.scaledGains(gains, strength: settings.strength)
        let bp = PageCleanupMath.blackPoint(for: settings.mode, strength: settings.strength)
        let r = PageCleanupMath.channelTransform(gain: scaled.x, blackPoint: bp)
        let g = PageCleanupMath.channelTransform(gain: scaled.y, blackPoint: bp)
        let b = PageCleanupMath.channelTransform(gain: scaled.z, blackPoint: bp)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = input
        matrix.rVector = CIVector(x: r.scale, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: g.scale, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: b.scale, w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        matrix.biasVector = CIVector(x: r.bias, y: g.bias, z: b.bias, w: 0)
        let space = rgbSpace(of: image)
        guard let out = matrix.outputImage?.cropped(to: input.extent),
              let cleaned = context.createCGImage(out, from: out.extent, format: .RGBA8, colorSpace: space) else { return image }
        return cleaned
    }

    /// Draws a small copy of the page and estimates its paper colour.
    static func paperColor(of image: CGImage) -> SIMD3<Double>? {
        let side = 96
        let landscape = image.width >= image.height
        let w = landscape ? side : max(1, side * image.width / max(1, image.height))
        let h = landscape ? max(1, side * image.height / max(1, image.width)) : side
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let space = rgbSpace(of: image)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? PageCleanupMath.paperColor(rgba: pixels) : nil
    }
}
