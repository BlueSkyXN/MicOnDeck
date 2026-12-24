// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
import Testing
@testable import MicCore

private func request(_ setup: Bytes, length: UInt32 = 18, ordinal: UInt32 = 1) -> Data {
    var b = network(UInt32(1)) + network(ordinal) + network(UInt32(0x10002))
    b += network(UInt32(1)) + Bytes(repeating: 0, count: 8) + network(length)
    b += Bytes(repeating: 0, count: 12) + setup
    return Data(b)
}

private let importRequest = Data([1, 17, 128, 3, 0, 0, 0, 0, 49, 45, 49] + Bytes(repeating: 0, count: 29))
private let readDevice: Bytes = [128, 6, 0, 1, 0, 0, 18, 0]

@Test func configurationIsBoundedAndConsistent() throws {
    let bytes = CompositeDevice.configuration
    #expect(bytes[4] == 4)
    #expect(Int(bytes[2]) + 256 * Int(bytes[3]) == bytes.count)
    var offset = 0, endpoints = [UInt8](), groups = 0
    var seen = Set<UInt8>()
    while offset < bytes.count {
        let size = Int(bytes[offset])
        try #require(size >= 2 && offset + size <= bytes.count)
        switch bytes[offset + 1] {
        case 4: seen.insert(bytes[offset + 2])
        case 5: endpoints.append(bytes[offset + 2])
        case 11: groups += 1
        default: break
        }
        offset += size
    }
    #expect(seen == [0, 1, 2, 3])
    #expect(groups == 2)
    #expect(endpoints == [0x81, 0x82])
}

@Test func listAndImportAreSeparateConnections() throws {
    var machine = USBProtocol()
    let response = try machine.feed(Data([1, 17, 128, 5, 0, 0, 0, 0]))
    #expect(response.count == 340)
    #expect(response[11] == 1)
    #expect(response[311] == 2) // USB 全速
    #expect(response.suffix(16) == Data(CompositeDevice.interfaces))
    #expect(machine.phase == .finished)
    var unknown = importRequest
    unknown[10] = 57
    var invalid = USBProtocol()
    let rejection = try invalid.feed(unknown)
    #expect(rejection == Data([1, 17, 0, 3, 0, 0, 0, 1]))
    #expect(invalid.phase == .finished)
}

@Test func handlesSplitAndCoalescedControlRequests() throws {
    var machine = USBProtocol()
    var output = Data()
    for byte in importRequest { output += try machine.feed(Data([byte])) }
    #expect(output.count == 320)
    #expect(machine.phase == .attached)
    let a = request(readDevice, length: 8)
    let b = request(readDevice, ordinal: 2)
    #expect(try machine.feed(a.prefix(23)).isEmpty)
    let replies = try machine.feed(a.dropFirst(23) + b)
    #expect(replies.count == 48 * 2 + 26)
    #expect(replies[27] == 8)
    #expect(replies.suffix(18) == Data(CompositeDevice.device))
}

@Test func rejectsOversizedInputAndUnsupportedDescriptors() throws {
    var p = USBProtocol()
    _ = try p.feed(importRequest)
    let stalled = try p.feed(request([0x80, 6, 250, 3, 0, 0, 12, 0]))
    #expect(stalled.count == 48)
    #expect(stalled[20..<24] == Data([255, 255, 255, 224]))
    #expect(throws: USBProtocol.Failure.self) { try p.feed(request(readDevice, length: .max)) }
}

@Test func microphoneVolumeAndAlternateStateAreLocal() {
    var usb = CompositeDevice()
    #expect(usb.control([1, 11, 1, 0, 3, 0, 0, 0], payload: []) == [])
    #expect(usb.control([129, 10, 0, 0, 3, 0, 1, 0], payload: []) == [1])
    #expect(usb.control([1, 11, 1, 0, 8, 0, 0, 0], payload: []) == nil)
    #expect(usb.control([33, 1, 0, 2, 2, 5, 2, 0], payload: [0, 246]) == [])
    #expect(usb.control([161, 129, 0, 2, 2, 5, 2, 0], payload: []) == [0, 246])
    #expect(usb.control([161, 129, 0, 1, 1, 0, 34, 0], payload: [])?.count == 34)
}

@Test func neverOverwritesARealMicrophone() {
    let placeholder = InputDevice(id: 1, uid: "placeholder", name: CompositeDevice.product,
                                  transport: kAudioDeviceTransportTypeUSB, running: false)
    let phone = InputDevice(id: 2, uid: "phone", name: "手机",
                            transport: kAudioDeviceTransportTypeContinuityCaptureWired, running: false)
    let external = InputDevice(id: 3, uid: "external", name: "Headphones",
                               transport: kAudioDeviceTransportTypeBluetooth, running: false)
    var devices = AudioSnapshot()
    devices.inputs = [placeholder, phone, external]
    devices.defaultID = 3
    #expect(devices.fallback(previousUID: nil, autoSelect: true) == nil)
    devices.defaultID = 1
    #expect(devices.phone == phone)
    #expect(devices.fallback(previousUID: "external", autoSelect: true) == external)
    #expect(devices.fallback(previousUID: "missing", autoSelect: false) == nil)
    #expect(devices.fallback(previousUID: nil, autoSelect: true) == phone)
}

@Test func refusesMissingUnverifiedClient() async {
    await #expect(throws: MicError.self) { try await Client.verify(URL(fileURLWithPath: "/nonexistent/usbip.app")) }
}

@Test func normalizesOnlyContinuityDisplayNames() {
    let device = InputDevice(id: 9, uid: "test", name: "“示例 iPhone”的麦克风",
                             transport: kAudioDeviceTransportTypeContinuityCaptureWireless, running: false)
    #expect(device.displayName == "示例 iPhone")
    let other = InputDevice(id: 8, uid: "control", name: "External Microphone",
                            transport: kAudioDeviceTransportTypeUSB, running: false)
    #expect(other.displayName == other.name)
    #expect(!other.isPhone)
}

@Test func stopIsIdempotentWhileIdle() async {
    await MainActor.run {
        let session = USBSession()
        session.stop()
        session.stop()
        #expect(!session.attached)
        #expect(session.port == nil)
    }
}

@Test func rejectsInvalidVersionAndOversizedIsoPackets() throws {
    var p = USBProtocol()
    _ = try p.feed(importRequest)
    var iso = request(Bytes(repeating: 0, count: 8), length: 96)
    iso[19] = 2
    iso[35] = 1
    iso.append(contentsOf: Bytes(repeating: 0, count: 16))
    iso[55] = 97
    #expect(throws: USBProtocol.Failure.self) { try p.feed(iso) }
    var malformed = USBProtocol()
    #expect(throws: USBProtocol.Failure.self) {
        try malformed.feed(Data([0, 1, 128, 5, 0, 0, 0, 0]))
    }
}
