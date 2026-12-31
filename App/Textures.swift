import CoreGraphics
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
        try await make(width: 256, height: 256) { x, y in
            SIMD3(repeating: falloff(Float(x), Float(y), size: 256))
        }
    }

    /// 가운데가 살짝 밝은 짙은 남색 배경.
    static func backdrop() async throws -> TextureResource {
        try await make(width: 512, height: 512) { x, y in
            let light = falloff(Float(x), Float(y), size: 512)
            return SIMD3(0.015, 0.02, 0.05) + SIMD3(0.03, 0.04, 0.09) * light
        }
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
