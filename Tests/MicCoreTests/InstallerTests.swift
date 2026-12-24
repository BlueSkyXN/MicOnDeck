// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import MicCore

private let environment = ProcessInfo.processInfo.environment
private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MODTest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}

@Test func usesOfficialReleaseHostsOnly() {
    #expect(ClientInstaller.allows(ClientInstaller.asset))
    #expect(ClientInstaller.allows(URL(string: "https://release-assets.githubusercontent.com/a")))
    for path in ["http://github.com/file", "https://github.com.invalid/t", "https://example.com/file",
                 "https://github.com:8090/file", "https://abc@github.com/file", "file:///tmp/client.dmg"] {
        #expect(!ClientInstaller.allows(URL(string: path)))
    }
}

@Test func clientSearchPrefersTheSelfContainedCopy() throws {
    let root = try temporaryFolder()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let paths = (0...3).map { root.appendingPathComponent("\($0).app") }
    for path in paths { try fm.createDirectory(at: path, withIntermediateDirectories: false) }
    for index in paths.indices {
        let found = Client.locate(embedded: paths[0], custom: paths[1], managed: paths[2], others: [paths[3]])
        #expect(found == paths[index])
        try fm.removeItem(at: paths[index])
    }
    #expect(Client.locate(embedded: paths[0], custom: nil, managed: paths[2], others: []) == nil)
}

@Test func rejectsTruncatedOrIncorrectImagesBeforeMounting() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let target = root.appendingPathComponent("usbip.app")
    for bytes in [Data(), Data(repeating: 0, count: ClientInstaller.imageSize)] {
        await #expect(throws: MicError.self) {
            _ = try await ClientInstaller.install(bytes, at: target) { _ in }
        }
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
}

@Test func canceledSetupDoesNotTouchDestination() async throws {
    let directory = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: directory) }
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await ClientInstaller.prepare(from: nil, at: directory.appendingPathComponent("usbip.app")) { _ in }
    }
    await #expect(throws: CancellationError.self) { _ = try await task.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
}

/// 以下两项仅在显式提供测试输入时运行。不调用第三方程序，不修改用户的正式组件目录。
@Test(.enabled(if: environment["MICONDECK_TEST_DMG"] != nil))
func preparesAndRepairsLocalClient() async throws {
    let source = try #require(environment["MICONDECK_TEST_DMG"])
    let sourceURL = URL(fileURLWithPath: source)
    let root = try temporaryFolder()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let client = root.appendingPathComponent("usbip.app")
    try fm.createDirectory(at: client, withIntermediateDirectories: false)
    try Data("previous".utf8).write(to: client.appendingPathComponent("marker"))
    for _ in 0..<2 {
        let url = try await ClientInstaller.prepare(from: sourceURL, at: client) { _ in }
        #expect(url == client)
        _ = try await Client.verify(url)
    }
    let entries = try fm.contentsOfDirectory(atPath: root.path)
    #expect(entries.allSatisfy { !$0.hasPrefix(".staging") })
    let old = try #require(entries.first(where: { $0.hasPrefix(".previous-") }))
    #expect(try String(contentsOf: root.appendingPathComponent(old + "/marker"), encoding: .utf8) == "previous")
}

@Test(.enabled(if: environment["MICONDECK_TEST_DOWNLOAD"] == "1"))
func downloadsOfficialReleaseAndChecksExtractedApp() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try await ClientInstaller.prepare(from: nil, at: root.appendingPathComponent("usbip.app")) { _ in }
    _ = try await Client.verify(url)
}
