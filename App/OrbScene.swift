import AppKit
import OrbCore
import RealityKit

/// 카메라, 배경, 입자 구체, 위성을 담은 3D 장면.
@MainActor
final class OrbScene {
    /// 구체의 아래 끝이 화면 바닥에서 얼마나 위에 있는지. 카메라 값을 바꾸면 함께 바꾼다.
    static let bottomShare: CGFloat = 0.33

    let root = Entity()
    var updates: EventSubscription?

    private let field = ParticleField(count: 6000)
    private var animator = OrbAnimator()
    private var time = 0.0

    private var cloud: ParticleCloud?
    private var glow = ModelEntity()
    private var satellites: [ModelEntity] = []

    private var building: Task<Void, Never>?

    /// 장면을 한 번만 만든다. 커튼을 다시 열면 만들어 둔 것을 그대로 쓴다.
    func prepare() async {
        let task = building ?? Task {
            do { try await build() } catch { NSLog("오브 장면을 만들지 못했습니다: \(error)") }
        }
        building = task
        await task.value
    }

    private func build() async throws {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 40
        // 카메라를 조금 내리면 구체가 화면 위쪽으로 올라가 아래에 입력칸 자리가 생긴다.
        camera.position = [0, -0.3, 6]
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

    /// `level`이 nil이면 가짜 목소리로 움직인다(미리 보기).
    func advance(by seconds: Float, state: OrbState, level: Float?) {
        time += Double(seconds)
        animator.state = state
        animator.level = level ?? DemoVoice.level(at: time)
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
