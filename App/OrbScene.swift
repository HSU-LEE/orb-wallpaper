import AppKit
import OrbCore
import RealityKit

/// 카메라, 배경, 입자 구체, 위성을 담은 3D 장면.
@MainActor
final class OrbScene {
    let root = Entity()
    var updates: EventSubscription?

    private let field = ParticleField(count: 6000)
    private var animator = OrbAnimator()
    private var time = 0.0

    private var cloud: ParticleCloud?
    private var glow = ModelEntity()
    private var satellites: [ModelEntity] = []

    func build() async throws {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 40
        camera.position.z = 6
        root.addChild(camera)

        let backdrop = ModelEntity(
            mesh: .generatePlane(width: 40, height: 20),
            materials: [UnlitMaterial(texture: try await Textures.backdrop())]
        )
        backdrop.position.z = -6
        root.addChild(backdrop)

        // 빛은 더하기 합성으로 그린다. 겹칠수록 밝아지고, 그리는 순서가 달라도 결과가 같다.
        var additive = UnlitMaterial.Program.Descriptor()
        additive.blendMode = .add
        additive.applyPostProcessToneMap = false
        var light = UnlitMaterial(program: await UnlitMaterial.Program(descriptor: additive))
        light.writesDepth = false

        light.color = .init(tint: .white, texture: .init(try await Textures.glow()))
        glow = ModelEntity(mesh: .generatePlane(width: 6, height: 6), materials: [light])
        glow.position.z = -1.5
        root.addChild(glow)

        for _ in 0..<3 {
            let satellite = ModelEntity(mesh: .generateSphere(radius: 0.03), materials: [UnlitMaterial(color: .white)])
            satellite.addChild(ModelEntity(mesh: .generatePlane(width: 0.6, height: 0.6), materials: [light]))
            root.addChild(satellite)
            satellites.append(satellite)
        }

        light.color = .init(tint: .white, texture: .init(try await Textures.dots(shades: ParticleCloud.shades)))
        let cloud = try ParticleCloud(count: field.count, material: light)
        root.addChild(cloud.entity)
        self.cloud = cloud

        draw()
    }

    func advance(by seconds: Float, state: OrbState) {
        time += Double(seconds)
        animator.state = state
        // 3단계에서 진짜 마이크와 음성 합성의 소리 크기로 바꾼다.
        animator.level = state == .listening || state == .speaking ? DemoVoice.level(at: time) : 0
        animator.advance(by: seconds)
        draw()
    }

    private func draw() {
        let color = animator.look.color
        cloud?.show(field.particles(for: animator), color: NSColor(color))
        glow.setTint(NSColor(color * 0.45))
        for (entity, satellite) in zip(satellites, animator.satellites(count: satellites.count)) {
            entity.position = satellite.position
            entity.scale = .one * max(satellite.scale, 0.001)
            entity.isEnabled = satellite.scale > 0.01
            entity.setTint(NSColor(color * 0.3 + 0.7))
            (entity.children.first as? ModelEntity)?.setTint(NSColor(color))
        }
    }
}

private extension ModelEntity {
    func setTint(_ tint: NSColor) {
        guard var material = model?.materials.first as? UnlitMaterial else { return }
        material.color.tint = tint
        model?.materials = [material]
    }
}

extension NSColor {
    convenience init(_ rgb: SIMD3<Float>) {
        self.init(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }
}
