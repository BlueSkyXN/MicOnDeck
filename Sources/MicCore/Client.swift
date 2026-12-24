// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

public struct MicError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ description: String) { errorDescription = description }
}

public enum Client {
    public static let release = URL(string: "https://github.com/karstx/usbip-macos/releases/tag/v0.1.0")!
    static let digest = "c000fda66e84b616e8b16436bb380da5b0ade39f78088261b110e5752330a632"
    static let requirement = #"anchor apple generic and identifier "net.karstx.usbip" and certificate leaf[subject.OU] = "DXEF6FH82Q" and entitlement["com.apple.developer.usb.host-controller-interface"] exists"#

    public static var embedded: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/usbip.app")
    }

    public static var managed: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("MicOnDeck/Components/v0.1.0/usbip.app")
    }

    public static func locate(custom: URL? = nil) -> URL? {
        locate(embedded: embedded, custom: custom, managed: managed, others: [
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("usbip.app"),
            URL(fileURLWithPath: "/Applications/usbip.app"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/usbip.app")
        ])
    }

    static func locate(embedded: URL, custom: URL?, managed: URL, others: [URL]) -> URL? {
        let candidates = [embedded, custom, managed] + others.map(Optional.some)
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 仅接受已核验过的原始通用二进制。文件名和 Info.plist 本身不是信任依据。
    public static func verify(_ app: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let app = app.resolvingSymlinksInPath()
            let executable = app.appendingPathComponent("Contents/MacOS/usbip-macos")
            guard executable.resolvingSymlinksInPath().path == executable.path,
                  FileManager.default.isExecutableFile(atPath: executable.path),
                  let data = try? Data(contentsOf: executable, options: [.mappedIfSafe]),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else {
                throw MicError("请选择官方 v0.1.0 的 usbip.app，文件或版本与已验证的客户端不符。")
            }
            try check("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + requirement, app.path],
                      "客户端签名或 USB 授权校验失败，请重新获取官方版本。")
            try check("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path],
                      "macOS 未通过客户端安全检查，请检查来源或重新下载。")
            return executable
        }.value
    }

    static func check(_ path: String, _ arguments: [String], _ message: String) throws {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: path)
        tool.arguments = arguments
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        try tool.run()
        let limit = Date().addingTimeInterval(25)
        while tool.isRunning && Date() < limit { Thread.sleep(forTimeInterval: 0.05) }
        if tool.isRunning {
            tool.terminate()
            throw MicError("客户端校验超时，请检查系统状态后重试。")
        }
        guard tool.terminationStatus == 0 else { throw MicError(message) }
    }
}

/// 一次模拟会话只持有自己创建的监听器和子进程。重连时旧回调不能影响新会话。
@MainActor
public final class USBSession {
    private var server: LoopbackServer?
    private var client: Process?
    public private(set) var port: UInt16?
    public var onDisconnect: (() -> Void)?
    public var attached: Bool { server?.attached == true && client?.isRunning == true }
    public init() {}

    public func start(app: URL) async throws {
        guard server == nil && client == nil else { throw MicError("已有会话正在启动。") }
        let listener = try LoopbackServer()
        server = listener
        do {
            let binary = try await Client.verify(app)
            try Task.checkCancellation()
            guard server === listener else { throw CancellationError() }
            let bound = try await listener.start()
            try Task.checkCancellation()
            guard server === listener else { throw CancellationError() }
            port = bound
            let task = Process()
            task.executableURL = binary
            task.arguments = ["-r", "127.0.0.1", "-p", String(bound), "attach", "--busid", "1-1"]
            task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            listener.lost = { [weak self, weak listener] in
                guard let self, let listener, self.server === listener else { return }
                self.onDisconnect?()
            }
            task.terminationHandler = { [weak self] process in
                Task { @MainActor in
                    guard let self, self.client === process else { return }
                    self.onDisconnect?()
                }
            }
            try task.run()
            client = task
            for _ in 0..<100 {
                if attached { return }
                guard client === task, task.isRunning else { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw MicError("USB 客户端未能接入。请先退出其他模拟工具，再重试。")
        } catch {
            if server === listener { stop() }
            throw error
        }
    }

    public func stop() {
        let old = client
        client = nil
        old?.terminationHandler = nil
        if let old, old.isRunning { old.terminate() }
        server?.stop()
        server = nil
        port = nil
    }
}
