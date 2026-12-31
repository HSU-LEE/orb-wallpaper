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

    /// 만드는 데 시간이 걸리는 재료들. 한 번 만들어 계속 쓴다.
    struct Parts {
        let glow: UnlitMaterial
        let dots: UnlitMaterial
    }

    private static var loading: Task<Parts, any Error>?

    /// 앱을 켤 때 미리 불러 두면 커튼을 처음 열 때 기다리지 않는다.
    static func parts() async throws -> Parts {
        // RealityKit 엔진은 처음 쓰일 때 켜지는데, 메인 스레드가 아니면 앱이 강제로 종료된다.
        // 아래의 Program은 다른 스레드에서 만들어지므로 그 전에 여기서 메시를 하나 만들어 엔진을 켠다.
        _ = MeshResource.generatePlane(width: 1, height: 1)
        let task = loading ?? Task {
            // 빛은 더하기 합성으로 그린다. 겹칠수록 밝아지고, 그리는 순서가 달라도 결과가 같다.
            var additive = UnlitMaterial.Program.Descriptor()
            additive.blendMode = .add
            additive.applyPostProcessToneMap = false
            var glow = UnlitMaterial(program: await UnlitMaterial.Program(descriptor: additive))
            glow.writesDepth = false
            var dots = glow
            glow.color = .init(tint: .white, texture: .init(try await Textures.glow()))
            dots.color = .init(tint: .white, texture: .init(try await Textures.dots(shades: ParticleCloud.shades)))
            return Parts(glow: glow, dots: dots)
        }
        loading = task
        return try await task.value
    }

    private let field = ParticleField(count: 6000)
    private var animator: OrbAnimator
    private var time = 0.0

    private let cloud: ParticleCloud
    private let glow: ModelEntity
    private var satellites: [ModelEntity] = []

    /// `aspect`는 화면의 가로를 세로로 나눈 값.
    init(parts: Parts, backdrop texture: TextureResource, aspect: Float, state: OrbState) throws {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 40
        // 카메라를 조금 내리면 구체가 화면 위쪽으로 올라가 아래에 입력칸 자리가 생긴다.
        camera.position = [0, -0.3, 6]
        root.addChild(camera)

        // 카메라에서 12만큼 떨어진 곳에서 화면을 꼭 채우는 크기. 가장자리가 보이지 않게 조금 크게 한다.
        let height = 2 * 12 * tan(Float.pi / 9) * 1.02
        var paper = UnlitMaterial(applyPostProcessToneMap: false)
        paper.color = .init(tint: .white, texture: .init(texture))
        let backdrop = ModelEntity(mesh: .generatePlane(width: height * aspect, height: height), materials: [paper])
        backdrop.position = [0, camera.position.y, -6]
        root.addChild(backdrop)

        glow = ModelEntity(mesh: .generatePlane(width: 6, height: 6), materials: [parts.glow])
        glow.position.z = -1.5
        root.addChild(glow)

        for _ in 0..<3 {
            let satellite = ModelEntity(mesh: .generateSphere(radius: 0.03), materials: [UnlitMaterial(color: .white)])
            satellite.addChild(ModelEntity(mesh: .generatePlane(width: 0.6, height: 0.6), materials: [parts.glow]))
            root.addChild(satellite)
            satellites.append(satellite)
        }

        animator = OrbAnimator(state: state)
        cloud = try ParticleCloud(count: field.count, material: parts.dots)
        root.addChild(cloud.entity)
        draw()
    }

    func advance(by seconds: Float, state: OrbState, level: Float?) {
        time += Double(seconds)
        animator.state = state
        animator.level = level ?? DemoVoice.level(at: time)
        animator.advance(by: seconds)
        draw()
    }

    private func draw() {
        let color = animator.look.color
        cloud.show(field.particles(for: animator), color: NSColor(color))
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
