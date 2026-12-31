import CModel
import Foundation

struct Tensor {
    enum Values {
        case floats([Float])
        case integers([Int64])
    }
    var values: Values
    var shape: [Int64]

    init(_ floats: [Float], _ shape: [Int]) { (values, self.shape) = (.floats(floats), shape.map(Int64.init)) }
    init(_ integers: [Int64], _ shape: [Int]) { (values, self.shape) = (.integers(integers), shape.map(Int64.init)) }

    var floats: [Float] { if case .floats(let floats) = values { floats } else { [] } }
}

public struct VoiceError: Error, CustomStringConvertible {
    public let description: String
}

final class Model {
    private let handle: OpaquePointer

    init(_ file: URL, threads: Int) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = cmodel_open(file.path, Int32(threads), &error) else { throw Self.take(error) }
        self.handle = handle
    }

    deinit { cmodel_close(handle) }

    func run(_ inputs: [(name: String, tensor: Tensor)], output name: String) throws -> Tensor {
        // C가 계산하는 동안 값들이 제자리에 있도록 잠시 직접 관리하는 메모리에 옮겨 둔다.
        var cleanups: [() -> Void] = []
        defer { cleanups.forEach { $0() } }
        func hold<T>(_ array: [T]) -> UnsafePointer<T> {
            let memory = UnsafeMutableBufferPointer<T>.allocate(capacity: max(array.count, 1))
            _ = memory.initialize(from: array)
            cleanups.append { memory.deallocate() }
            return UnsafePointer(memory.baseAddress!)
        }
        let raw = inputs.map { name, tensor in
            var input = CModelInput()
            input.name = hold(Array(name.utf8CString))
            switch tensor.values {
            case .floats(let values): input.floats = hold(values)
            case .integers(let values): input.integers = hold(values)
            }
            input.shape = hold(tensor.shape)
            input.rank = tensor.shape.count
            return input
        }
        var output = CModelOutput()
        var error: UnsafeMutablePointer<CChar>?
        guard cmodel_run(handle, raw, raw.count, name, &output, &error) == 1 else { throw Self.take(error) }
        defer { free(output.values) }
        let shape = withUnsafeBytes(of: output.shape) { Array($0.bindMemory(to: Int64.self).prefix(output.rank)) }
        return Tensor(Array(UnsafeBufferPointer(start: output.values, count: output.count)), shape.map(Int.init))
    }

    private static func take(_ error: UnsafeMutablePointer<CChar>?) -> VoiceError {
        defer { free(error) }
        return VoiceError(description: error.map { String(cString: $0) } ?? "알 수 없는 오류")
    }
}
