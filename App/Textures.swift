import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import RealityKit

/// 이미지 파일 없이 코드로 만드는 텍스처들.
@MainActor
enum Textures {
    /// 가운데가 밝은 점을 어두운 것부터 밝은 것까지 가로로 늘어놓은 그림.
    static func dots(shades: Int) async throws -> TextureResource {
        let cell = 64
        return try await make(width: cell * shades, height: cell) { x, y in
            let shade = Float(x / cell + 1) / Float(shades)
            // 가운데를 넓게 꽉 채워 또렷한 점으로 만들고, 가장자리만 흐리게 한다.
            let light = shade * min(1, 3 * falloff(Float(x % cell), Float(y), size: Float(cell)))
            return SIMD3(repeating: light)
        }
    }

    /// 구체 뒤에 깔리는 넓은 빛.
    static func glow() async throws -> TextureResource {
        try await make(width: 512, height: 512) { x, y in
            let light = falloff(Float(x), Float(y), size: 512)
            // 어두운 곳에서 색이 층져 보이지 않도록 아주 작은 잡음을 섞는다.
            return SIMD3(repeating: light * light * 0.6 + light * 0.4 + (light > 0 ? Float.random(in: -0.004...0.004) : 0))
        }
    }

    /// 사용자의 배경화면을 흐리고 어둡게 한 것. 커튼이 원래 화면의 일부처럼 보이게 한다.
    static func backdrop(for screen: NSScreen) async throws -> TextureResource {
        let size = CGSize(width: 384, height: 384 * screen.frame.height / screen.frame.width)
        let base = wallpaper(of: screen, filling: size) ?? CIImage(color: CIColor(red: 0.10, green: 0.13, blue: 0.24)).cropped(to: CGRect(origin: .zero, size: size))
        let soft = base.clampedToExtent().applyingGaussianBlur(sigma: 26)
            // 어떤 배경화면이든 흰 글자와 구체가 잘 보일 만큼 어둡게 하고, 색은 조금 살린다.
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25, kCIInputBrightnessKey: 0, kCIInputContrastKey: 1])
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -2.6])
            .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.6, kCIInputRadiusKey: 2])
            .cropped(to: CGRect(origin: .zero, size: size))
        guard let image = CIContext().createCGImage(soft, from: soft.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            throw Failure.imageNotCreated
        }
        return try await TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .none))
    }

    /// 큰 사진도 빨리 열도록 작은 크기로만 읽는다. 움직이는 배경화면처럼 읽을 수 없는 것이면 nil.
    private static func wallpaper(of screen: NSScreen, filling size: CGSize) -> CIImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary)
        else { return nil }
        let image = CIImage(cgImage: small)
        let scale = max(size.width / image.extent.width, size.height / image.extent.height)
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (size.width - image.extent.width * scale) / 2, y: (size.height - image.extent.height * scale) / 2))
    }

    /// 가운데 1, 가장자리 0.
    private static func falloff(_ x: Float, _ y: Float, size: Float) -> Float {
        let dx = (x + 0.5) / size * 2 - 1, dy = (y + 0.5) / size * 2 - 1
        let edge = max(0, 1 - (dx * dx + dy * dy).squareRoot())
        return edge * edge
    }

    private enum Failure: Error { case imageNotCreated }

    private static func make(
        width: Int, height: Int, color: (Int, Int) -> SIMD3<Float>
    ) async throws -> TextureResource {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let rgb = color(x, y)
                for channel in 0..<3 {
                    pixels[(y * width + x) * 4 + channel] = UInt8(min(max(rgb[channel], 0), 1) * 255)
                }
            }
        }
        let image = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage()
        }
        guard let image else { throw Failure.imageNotCreated }
        return try await TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .none))
    }
}
