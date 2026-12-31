import AppKit
import AVFoundation
import CoreImage
import ScreenCaptureKit

/// 화면과 카메라를 한 장씩 찍는다. 찍은 것은 어디에도 저장하지 않는다.
@MainActor
final class Eyes {
    enum Problem: LocalizedError {
        case noScreenPermission, noCameraPermission, noCamera, failed

        var errorDescription: String? {
            switch self {
            case .noScreenPermission: "화면을 볼 권한이 없다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 오브를 켜고 앱을 다시 열어야 한다고 알릴 것."
            case .noCameraPermission: "카메라 권한이 없다. 시스템 설정 > 개인정보 보호 및 보안 > 카메라에서 오브를 켜야 한다고 알릴 것."
            case .noCamera: "이 Mac에서 카메라를 찾지 못했다."
            case .failed: "사진을 찍지 못했다."
            }
        }
    }

    /// 오브 자신의 창은 빼고 그 뒤의 화면을 찍는다.
    func screen() async throws -> Data {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { throw Problem.noScreenPermission }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { throw Problem.failed }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let configuration = SCStreamConfiguration()
        // 글자를 읽을 수 있으면서 너무 크지 않은 크기.
        let scale = min(2, 1800 / Double(max(display.width, display.height)))
        (configuration.width, configuration.height) = (Int(Double(display.width) * scale), Int(Double(display.height) * scale))
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []), configuration: configuration
        )
        return try Self.jpeg(CIImage(cgImage: image))
    }

    func camera() async throws -> Data {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Problem.noCameraPermission }
        guard let device = AVCaptureDevice.default(for: .video) else { throw Problem.noCamera }
        return try await Camera(device).shoot()
    }

    fileprivate nonisolated static func jpeg(_ image: CIImage) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = CIContext().jpegRepresentation(of: image, colorSpace: space, options: [
                  CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.75,
              ])
        else { throw Problem.failed }
        return data
    }
}

/// 카메라를 켜고, 밝기가 맞춰질 만큼 기다렸다가 한 장을 얻고 바로 끈다.
private final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "orb.camera")
    private var skipped = 0
    private var done: CheckedContinuation<Data, any Error>?

    init(_ device: AVCaptureDevice) throws {
        super.init()
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureVideoDataOutput()
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Eyes.Problem.failed }
        session.sessionPreset = .high
        session.addInput(input)
        session.addOutput(output)
    }

    func shoot() async throws -> Data {
        defer { queue.async { [session] in session.stopRunning() } }
        return try await withCheckedThrowingContinuation { done in
            queue.async {
                self.done = done
                self.session.startRunning()
            }
            queue.asyncAfter(deadline: .now() + 8) { self.finish(.failure(Eyes.Problem.failed)) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        skipped += 1
        guard skipped > 20, done != nil, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
        finish(Result { try Eyes.jpeg(image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))) })
    }

    private func finish(_ result: Result<Data, any Error>) {
        done?.resume(with: result)
        done = nil
    }
}
