// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation

public struct InputDevice: Equatable, Identifiable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let transport: UInt32
    public let running: Bool

    public var isPhone: Bool {
        transport == kAudioDeviceTransportTypeContinuityCaptureWireless ||
        transport == kAudioDeviceTransportTypeContinuityCaptureWired
    }

    /// 仅收紧连续互通设备的显示名。Core Audio 中的原始名称和 UID 不变。
    public var displayName: String {
        guard isPhone else { return name }
        if name.hasPrefix("“"), name.hasSuffix("”的麦克风") {
            return String(name.dropFirst().dropLast("”的麦克风".count))
        }
        if name.hasSuffix(" Microphone") { return String(name.dropLast(" Microphone".count)) }
        return name
    }

    public var isPlaceholder: Bool {
        transport == kAudioDeviceTransportTypeUSB && name.hasPrefix(CompositeDevice.product)
    }
}

public struct AudioSnapshot: Equatable, Sendable {
    public var inputs: [InputDevice] = []
    public var defaultID: AudioDeviceID = 0
    public init() {}

    public var current: InputDevice? { inputs.first { $0.id == defaultID } }
    public var phone: InputDevice? {
        if let current, current.isPhone { return current }
        return inputs.first { $0.isPhone && $0.running } ?? inputs.first(where: \.isPhone)
    }
    public var hasPlaceholder: Bool { inputs.contains(where: \.isPlaceholder) }

    /// 在系统自动切到占位输入时尽量恢复原设备，不覆盖用户新选中的真实设备。
    public func fallback(previousUID: String?, autoSelect: Bool) -> InputDevice? {
        guard current?.isPlaceholder == true else { return nil }
        if let previousUID, let d = inputs.first(where: { $0.uid == previousUID && !$0.isPlaceholder }) {
            return d
        }
        return autoSelect ? phone : nil
    }
}

public enum AudioInputs {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var key = address(selector)
        var value: UInt32 = 0
        var n = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(object, &key, 0, nil, &n, &value) == noErr else { return 0 }
        return value
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var key = address(selector)
        var value: Unmanaged<CFString>?
        var n = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(object, &key, 0, nil, &n, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    /// 只读设备属性，不创建 AudioUnit、输入 tap 或录音会话。
    public static func read() -> AudioSnapshot {
        var result = AudioSnapshot()
        var devices = address(kAudioHardwarePropertyDevices)
        var n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &devices, 0, nil, &n) == noErr, n > 0 else { return result }
        var ids = [AudioDeviceID](repeating: 0, count: Int(n) / MemoryLayout<AudioDeviceID>.size)
        let status = ids.withUnsafeMutableBytes { ptr in
            AudioObjectGetPropertyData(system, &devices, 0, nil, &n, ptr.baseAddress!)
        }
        guard status == noErr else { return result }
        result.defaultID = number(system, kAudioHardwarePropertyDefaultInputDevice)
        for id in ids where id != 0 {
            var streams = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size > 0,
                  let name = string(id, kAudioObjectPropertyName),
                  let uid = string(id, kAudioDevicePropertyDeviceUID) else { continue }
            result.inputs.append(InputDevice(id: id, uid: uid, name: name,
                transport: number(id, kAudioDevicePropertyTransportType),
                running: number(id, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0))
        }
        return result
    }

    public static func select(_ device: InputDevice) throws {
        guard !device.isPlaceholder, read().inputs.contains(where: { $0.uid == device.uid && $0.id == device.id }) else {
            throw MicError("输入设备已变化，请稍后重新选择。")
        }
        var id = device.id
        var key = address(kAudioHardwarePropertyDefaultInputDevice)
        let status = AudioObjectSetPropertyData(system, &key, 0, nil, UInt32(MemoryLayout.size(ofValue: id)), &id)
        guard status == noErr else { throw MicError("系统无法切换音频输入（\(status)），请在声效设置中选择。") }
    }
}
