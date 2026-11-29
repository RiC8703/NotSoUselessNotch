import AppKit
import CoreImage

/// Builds the "what's behind the glass" image for a card on the lock screen.
///
/// The system blur can't see the lock-screen wallpaper (it's drawn by another
/// process), so we take the desktop wallpaper, aspect-fill it to the screen the
/// way macOS does, cut out the piece under the card and blur it ourselves.
enum WallpaperBackdrop {
    private static let context = CIContext()
    /// Decoded wallpapers by file (each display can have its own).
    private static var cache: [URL: CIImage] = [:]

    /// Loads (and caches) the wallpaper for a screen. Call this at launch: if the file is in a
    /// protected folder, the permission prompt must appear while the user can still answer it.
    @discardableResult
    static func preload(for screen: NSScreen) -> CIImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            Log.write("backdrop: no desktop image URL")
            return nil
        }
        if let cached = cache[url] { return cached }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            Log.write("backdrop: can't read wallpaper at \(url.path): \(error.localizedDescription)")
            return nil
        }
        guard let image = CIImage(data: data) else {
            Log.write("backdrop: wallpaper isn't a still image: \(url.path)")
            return nil
        }
        // Render once into memory so later crops don't touch the file again.
        guard let rendered = context.createCGImage(image, from: image.extent) else {
            Log.write("backdrop: can't decode wallpaper at \(url.path)")
            return nil
        }
        let baked = CIImage(cgImage: rendered)
        cache[url] = baked
        Log.write("backdrop: loaded \(url.lastPathComponent) \(Int(image.extent.width))×\(Int(image.extent.height))")
        return baked
    }

    /// - Parameters:
    ///   - cardFrame: the card's frame in global screen coordinates (AppKit, bottom-left origin).
    static func make(for screen: NSScreen, cardFrame: CGRect, blur: Double = 28) -> NSImage? {
        guard let source = preload(for: screen) else { return nil }
        let local = cardFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let key = "\(NSWorkspace.shared.desktopImageURL(for: screen)?.path ?? "")|\(screen.frame.size)|\(screen.backingScaleFactor)|\(local)|\(blur)"
        if let cached = crops[key] { return cached }
        let image = render(source, screen: screen, local: local, blur: blur)
        if crops.count > 8 { crops.removeAll() }
        crops[key] = image
        return image
    }

    /// Blurred crops by wallpaper, screen and card position.
    private static var crops: [String: NSImage?] = [:]

    private static func render(_ source: CIImage, screen: NSScreen, local: CGRect, blur: Double) -> NSImage? {

        let scale = screen.backingScaleFactor
        let screenSize = CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)

        // Aspect-fill the wallpaper to the screen, centered.
        let fill = max(screenSize.width / source.extent.width, screenSize.height / source.extent.height)
        let scaled = source
            .transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: fill, y: fill))
        let offset = CGPoint(x: (scaled.extent.width - screenSize.width) / 2,
                             y: (scaled.extent.height - screenSize.height) / 2)

        // Card rect in wallpaper pixel space.
        let crop = CGRect(x: local.minX * scale + offset.x, y: local.minY * scale + offset.y,
                          width: local.width * scale, height: local.height * scale)

        let blurred = scaled
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur * scale])
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.35,
                kCIInputBrightnessKey: -0.04
            ])
            .cropped(to: crop)

        guard let cg = context.createCGImage(blurred, from: crop) else { return nil }
        return NSImage(cgImage: cg, size: local.size)
    }
}
