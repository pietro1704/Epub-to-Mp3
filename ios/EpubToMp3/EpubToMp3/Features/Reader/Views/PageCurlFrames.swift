import CoreImage
import Foundation

/// The frames of the Books page curl, shared by every Apple reader. A forward turn peels the
/// outgoing sheet off its right edge toward the spine; a backward turn lays the previous sheet back.
struct PageCurlFrames {
    let outgoing: CGImage
    let incoming: CGImage
    let forward: Bool

    private static let context = CIContext()

    /// `progress` runs from 0 (the outgoing page) to 1 (the incoming page), so a pointer can drive it.
    func image(at progress: CGFloat) -> CGImage? {
        let progress = min(max(progress, 0), 1)
        let sheet = CIImage(cgImage: forward ? outgoing : incoming)
        let under = CIImage(cgImage: forward ? incoming : outgoing)
        if progress <= 0 || progress >= 1 {
            return progress <= 0 ? outgoing : incoming
        }
        let extent = sheet.extent
        // Its back is the same page showing through, faded into the page colour (the corner
        // pixel), so a dark theme never turns over white paper.
        let color = sheet.cropped(to: CGRect(x: extent.minX, y: extent.minY, width: 1, height: 1))
            .clampedToExtent().cropped(to: extent)
        let paper = sheet.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: color,
            kCIInputTimeKey: 0.7,
        ]).cropped(to: extent)
        // The shadow filter also paints a bright glint on the back, which turns a dark page grey.
        // A dark page has no visible shadow anyway, so it curls without either.
        var pixel = [UInt8](repeating: 0, count: 4)
        Self.context.render(color, toBitmap: &pixel, rowBytes: 4,
                            bounds: CGRect(x: extent.minX, y: extent.minY, width: 1, height: 1),
                            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let dark = Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]) < 3 * 96
        var parameters: [String: Any] = [
            kCIInputImageKey: sheet,
            kCIInputTargetImageKey: under,
            "inputBacksideImage": paper,
            "inputExtent": CIVector(cgRect: extent),
            kCIInputTimeKey: forward ? progress : 1 - progress,
            kCIInputAngleKey: CGFloat.pi,
            kCIInputRadiusKey: extent.width / 8,
        ]
        if dark { parameters["inputShadingImage"] = CIImage(color: .clear).cropped(to: extent) }
        let curl = CIFilter(name: dark ? "CIPageCurlTransition" : "CIPageCurlWithShadowTransition",
                            parameters: parameters)
        guard let output = curl?.outputImage else { return nil }
        return Self.context.createCGImage(output, from: extent)
    }
}
