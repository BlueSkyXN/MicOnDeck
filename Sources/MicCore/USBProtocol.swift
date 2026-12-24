// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 仅实现本地复合设备的导出、枚举与控制面。协议字段为大端，USB SETUP 包为小端。
struct USBProtocol {
    enum Failure: Error { case malformed, unsupported, oversized }
    enum Phase { case hello, attached, finished }
    private(set) var phase = Phase.hello
    private var input = Bytes()
    private var device = CompositeDevice()
    static let maxPayload = 65_536

    private static func fixed(_ text: String, count: Int) -> Bytes {
        Array(text.utf8.prefix(count)) + Bytes(repeating: 0, count: max(0, count - text.utf8.count))
    }

    private static let bus = fixed("1-1", count: 32)
    private static let record: Bytes = {
        var b = fixed("/sys/devices/platform/vhci_hcd.0/usb1/1-1", count: 256) + bus
        b += network(UInt32(1)) + network(UInt32(2)) + network(UInt32(2)) // USB_SPEED_FULL
        b += network(CompositeDevice.vendorID) + network(CompositeDevice.productID)
        b += [1, 0, 0xef, 2, 1, 1, 1, 4]
        return b
    }()

    private func field(_ offset: Int) -> UInt32 {
        input[offset..<(offset + 4)].reduce(0) { ($0 << 8) | UInt32($1) }
    }

    mutating func feed(_ data: Data) throws -> Data {
        guard phase != .finished, input.count + data.count <= 2 * Self.maxPayload else {
            throw Failure.oversized
        }
        input += data
        var output = Data()
        if phase == .hello {
            guard input.count >= 8 else { return output }
            guard input.prefix(2) == [1, 17], field(4) == 0 else { throw Failure.malformed }
            switch (input[2], input[3]) {
            case (128, 5):
                output += [1, 17, 0, 5, 0, 0, 0, 0, 0, 0, 0, 1]
                output += Self.record + CompositeDevice.interfaces
                phase = .finished
                return output
            case (128, 3):
                guard input.count >= 40 else { return output }
                guard input[8..<40].prefix(while: { $0 != 0 }).elementsEqual("1-1".utf8) else {
                    phase = .finished
                    return Data([1, 17, 0, 3, 0, 0, 0, 1])
                }
                input.removeFirst(40)
                output += [1, 17, 0, 3, 0, 0, 0, 0]
                output += Self.record
                phase = .attached
            default: throw Failure.unsupported
            }
        }
        while input.count >= 48 {
            let command = field(0)
            if command == 2 { // CMD_UNLINK。此设备没有排队中的传输。
                output += [0, 0, 0, 4] + Array(input[4..<20]) + Bytes(repeating: 0, count: 28)
                input.removeFirst(48)
                continue
            }
            guard command == 1, field(12) <= 1, field(16) <= 15 else { throw Failure.malformed }
            let reading = field(12) == 1
            let ep = field(16)
            let requested = Int(field(24))
            let count = ep == 0 ? 0 : max(0, Int(Int32(bitPattern: field(32))))
            guard requested <= Self.maxPayload, count <= 256 else { throw Failure.oversized }
            let tail = 48 + (reading ? 0 : requested)
            let size = tail + count * 16
            guard input.count >= size else { break }
            var status: Int32 = 0
            var reply = Bytes()
            var descriptors = Bytes()
            if ep == 0 {
                let setup = Array(input[40..<48])
                let length = Int(setup[6]) + 256 * Int(setup[7])
                if let answer = device.control(setup, payload: Array(input[48..<tail])) {
                    if reading { reply = Array(answer.prefix(min(length, requested))) }
                } else {
                    status = -32
                }
            } else if reading && ep == 2 && count > 0 {
                // 静音占位麦克风。macOS 客户端一般只会执行枚举。
                for n in 0..<count {
                    let offset = tail + 16 * n
                    let length = Int(field(offset + 4))
                    guard length <= 96, reply.count + length <= requested else { throw Failure.oversized }
                    descriptors += Array(input[offset..<(offset + 8)]) + network(UInt32(length)) + [0, 0, 0, 0]
                    reply += Bytes(repeating: 0, count: length)
                }
            } else {
                status = -32 // 不提供摄像头图像流
            }
            let actual = status == 0 ? (reading ? reply.count : requested) : 0
            output += [0, 0, 0, 3] + Array(input[4..<20])
            output += network(status) + network(UInt32(actual)) + [0, 0, 0, 0]
            output += network(UInt32(descriptors.count / 16)) + Bytes(repeating: 0, count: 12)
            output += reply + descriptors
            input.removeFirst(size)
            if output.count > 2 * Self.maxPayload { throw Failure.oversized }
        }
        return output
    }
}
