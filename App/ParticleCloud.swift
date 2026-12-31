import AppKit
import OrbCore
import RealityKit

/// 입자마다 작은 사각형 하나씩, 전부 메시 하나로 묶어 그린다.
/// 입자를 엔티티 4,000개로 만들면 느리지만 메시 하나는 한 번에 그려진다.
@MainActor
final class ParticleCloud {
    /// 점 텍스처에 들어 있는 밝기 단계의 수.
    static let shades = 8

    let entity: ModelEntity
    private let mesh: LowLevelMesh
    private let count: Int

    private struct Vertex {
        var position: SIMD3<Float> = .zero
        var uv: SIMD2<Float> = .zero
    }

    init(count: Int, material: UnlitMaterial) throws {
        self.count = count
        var descriptor = LowLevelMesh.Descriptor()
        descriptor.vertexCapacity = count * 4
        descriptor.indexCapacity = count * 6
        descriptor.indexType = .uint32
        descriptor.vertexAttributes = [
            .init(semantic: .position, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.position)!),
            .init(semantic: .uv0, format: .float2, offset: MemoryLayout<Vertex>.offset(of: \.uv)!),
        ]
        descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)]
        mesh = try LowLevelMesh(descriptor: descriptor)

        // 사각형 하나는 삼각형 두 개다. 이 연결 순서는 바뀌지 않으므로 한 번만 쓴다.
        mesh.withUnsafeMutableIndices { buffer in
            let indices = buffer.bindMemory(to: UInt32.self)
            for quad in 0..<count {
                for (offset, corner) in [0, 1, 2, 2, 1, 3].enumerated() {
                    indices[quad * 6 + offset] = UInt32(quad * 4 + corner)
                }
            }
        }
        // 화면 밖이라 판단해 그리지 않는 일이 없도록 구체가 가장 커졌을 때를 감싼다.
        mesh.parts.replaceAll([
            LowLevelMesh.Part(
                indexCount: count * 6, topology: .triangle,
                bounds: BoundingBox(min: .one * -2, max: .one * 2)
            )
        ])
        entity = ModelEntity(mesh: try MeshResource(from: mesh), materials: [material])
    }

    func show(_ particles: [Particle], color: NSColor) {
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { buffer in
            let vertices = buffer.bindMemory(to: Vertex.self)
            for (index, particle) in particles.prefix(count).enumerated() {
                let size = 0.012 + 0.016 * particle.brightness
                let shade = Float(min(Int(particle.brightness * Float(Self.shades)), Self.shades - 1))
                for corner in 0..<4 {
                    // 0: 왼쪽 아래, 1: 오른쪽 아래, 2: 왼쪽 위, 3: 오른쪽 위
                    let (x, y) = (Float(corner & 1), Float(corner >> 1))
                    vertices[index * 4 + corner] = Vertex(
                        position: particle.position + SIMD3((x * 2 - 1) * size, (y * 2 - 1) * size, 0),
                        uv: SIMD2((shade + x) / Float(Self.shades), y)
                    )
                }
            }
        }
        guard var material = entity.model?.materials.first as? UnlitMaterial else { return }
        material.color.tint = color
        entity.model?.materials = [material]
    }
}
