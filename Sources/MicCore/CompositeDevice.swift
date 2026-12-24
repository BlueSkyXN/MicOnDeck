// SPDX-License-Identifier: GPL-3.0-only
// USB/IP 与复合设备的参考实现见 THIRD_PARTY_NOTICES.md。
import Foundation

typealias Bytes = [UInt8]

func little<T: FixedWidthInteger>(_ value: T) -> Bytes {
    withUnsafeBytes(of: value.littleEndian, Array.init)
}

func network<T: FixedWidthInteger>(_ value: T) -> Bytes {
    withUnsafeBytes(of: value.bigEndian, Array.init)
}

/// 全速 UVC 1.0 + UAC 1.0。只向系统提供占位接口，不接触任何真实影音输入。
struct CompositeDevice {
    static let product = "MicOnDeck (Silent)"
    static let vendorID: UInt16 = 0x1209
    static let productID: UInt16 = 0xA10B
    static let interfaces: Bytes = [14, 1, 0, 0, 14, 2, 0, 0, 1, 1, 0, 0, 1, 2, 0, 0]

    static let device: Bytes = {
        var d: Bytes = [18, 1, 0, 2, 0xef, 2, 1, 64]
        d += little(vendorID) + little(productID)
        d += [0, 1, 1, 2, 3, 1]
        return d
    }()

    // 视频接口的帧规格与已验证的全速设备一致。UVC 头部的 wTotalLength 仅覆盖类描述符。
    static let configuration: Bytes = {
        var b: Bytes = [8, 11, 0, 2, 14, 3, 0, 0] // IAD，视频控制与流
        b += [9, 4, 0, 0, 0, 14, 1, 0, 0]
        b += [13, 36, 1, 0, 1, 40, 0] + little(UInt32(48_000_000)) + [1, 1]
        b += [18, 36, 2, 1, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0]
        b += [9, 36, 3, 2, 1, 1, 0, 1, 0]
        b += [9, 4, 1, 0, 0, 14, 2, 0, 0]
        b += [14, 36, 1, 1, 77, 0, 0x81, 0, 2, 0, 0, 0, 1, 0]
        b += [27, 36, 4, 1, 1] + Array("YUY2".utf8)
        b += [0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113, 16, 1, 0, 0, 0, 0]
        b += [30, 36, 5, 1, 0, 160, 0, 120, 0]
        let rate = little(UInt32(160 * 120 * 16 * 10))
        let interval = little(UInt32(1_000_000))
        b += rate + rate + little(UInt32(38_400)) + interval + [1] + interval
        b += [6, 36, 13, 1, 1, 4]
        b += [9, 4, 1, 1, 1, 14, 2, 0, 0]
        b += [7, 5, 0x81, 5, 255, 3, 1]

        // 输入终端 4 → 特征单元 5 → USB 输出终端 6。无扬声器端点。
        b += [8, 11, 2, 2, 1, 0, 0, 0]
        b += [9, 4, 2, 0, 0, 1, 1, 0, 0]
        b += [9, 36, 1, 0, 1, 39, 0, 1, 3]
        b += [12, 36, 2, 4, 1, 2, 0, 1, 0, 0, 0, 0]
        b += [9, 36, 6, 5, 4, 1, 3, 0, 0]
        b += [9, 36, 3, 6, 1, 1, 0, 5, 0]
        b += [9, 4, 3, 0, 0, 1, 2, 0, 0]
        b += [9, 4, 3, 1, 1, 1, 2, 0, 0]
        b += [7, 36, 1, 6, 1, 1, 0]
        b += [11, 36, 2, 1, 1, 2, 16, 1, 128, 187, 0] // 48 kHz，单声道 16 bit
        b += [9, 5, 0x82, 5, 96, 0, 1, 0, 0]
        b += [7, 37, 1, 0, 0, 0, 0]
        var header: Bytes = [9, 2]
        header += little(UInt16(9 + b.count))
        return header + [4, 1, 0, 128, 50] + b
    }()

    static func descriptor(type: UInt8, index: UInt8) -> Bytes? {
        switch (type, index) {
        case (1, 0): return device
        case (2, 0): return configuration
        case (3, 0): return [4, 3, 9, 4]
        case (3, 1...3):
            let string = ["MicOnDeck", product, "MOD-STANDBY-01"][Int(index) - 1]
            let body = string.utf16.flatMap { little($0) }
            return [UInt8(body.count + 2), 3] + body
        default: return nil
        }
    }

    private var alternates: Bytes = [0, 0, 0, 0]
    private var mute: UInt8 = 0
    private var volume: Int16 = -2560
    private var configurationValue: UInt8 = 1

    /// USB 控制请求中 nil 表示 STALL，空数组表示成功的零长度应答。
    mutating func control(_ setup: Bytes, payload: Bytes) -> Bytes? {
        guard setup.count == 8 else { return nil }
        let request = setup[1], value = setup[2], selector = setup[3]
        let interface = Int(setup[4])
        switch (setup[0], request) {
        case (0x80...0x82, 0): return [0, 0]
        case (0x00...0x02, 1), (0x00...0x02, 3), (0, 5): return []
        case (0x80, 6): return Self.descriptor(type: selector, index: value)
        case (0x80, 8): return [configurationValue]
        case (0, 9) where value <= 1:
            configurationValue = value
            alternates = [0, 0, 0, 0]
            return []
        case (0x81, 10) where interface < 4: return [alternates[interface]]
        case (1, 11) where interface < 4 && value <= (interface % 2 == 1 ? 1 : 0):
            alternates[interface] = value
            return []
        case (0xa1, _), (0x21, _):
            if interface == 1 && (selector == 1 || selector == 2) {
                switch request {
                case 1: return []
                case 0x86: return [3]
                case 0x85: return [34, 0]
                case 0x81...0x84, 0x87:
                    var probe: Bytes = [1, 0, 1, 1]
                    probe += little(UInt32(1_000_000)) + Bytes(repeating: 0, count: 10)
                    probe += little(UInt32(38_400)) + little(UInt32(1023))
                    probe += little(UInt32(48_000_000)) + [0, 0, 0, 0]
                    return probe
                default: return nil
                }
            }
            guard interface == 2, setup[5] == 5 else { return nil }
            switch (selector, request) {
            case (1, 1) where !payload.isEmpty: mute = payload[0] & 1; return []
            case (1, 0x81): return [mute]
            case (2, 1) where payload.count == 2:
                volume = Int16(bitPattern: UInt16(payload[0]) | UInt16(payload[1]) << 8)
                return []
            case (2, 0x81): return little(volume)
            case (2, 0x82): return little(Int16(-16128))
            case (2, 0x83): return little(Int16(0))
            case (2, 0x84): return little(Int16(256))
            default: return nil
            }
        default: return nil
        }
    }
}
