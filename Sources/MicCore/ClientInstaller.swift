// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import Darwin

/// 用户明确选择下载或导入后才准备依赖。应用更新和开机启动不触发网络请求。
public enum ClientInstaller {
    static let asset = URL(string: "https://github.com/karstx/usbip-macos/releases/download/v0.1.0/usbip-0.1.0.dmg")!
    static let imageSize = 3_649_545
    static let imageDigest = "fec0e423f11ad567398aa45da4ded1d7c2e531c569e5db7f8affc2e91d19aaf1"

    public enum Stage: Equatable, Sendable {
        case downloading(Int), checking, preparing, verifying
    }

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com"].contains(host)
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            ClientInstaller.allows(request.url) ? request : nil
        }
    }

    static func checkImage(_ data: Data) throws {
        guard data.count == imageSize,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == imageDigest else {
            throw MicError("镜像与官方 v0.1.0 校验值不符，已停止配置。请重新获取原始 DMG。")
        }
    }

    private static func download(_ progress: @MainActor @Sendable (Stage) -> Void) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config, delegate: RedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: asset)
        guard let http = response as? HTTPURLResponse, allows(http.url), http.statusCode == 200,
              http.expectedContentLength < 0 || http.expectedContentLength == imageSize else {
            throw MicError("无法获取官方镜像。请检查网络，或手动选择 v0.1.0 的 DMG。")
        }
        var data = Data(capacity: imageSize)
        for try await byte in bytes {
            guard data.count < imageSize else { throw MicError("下载大小异常，已停止配置。") }
            data.append(byte)
            if data.count.isMultiple(of: 65_536) {
                try Task.checkCancellation()
                await progress(.downloading(data.count * 100 / imageSize))
            }
        }
        return data
    }

    public static func prepare(from file: URL? = nil,
                               progress: @MainActor @Sendable (Stage) -> Void) async throws -> URL {
        try await prepare(from: file, at: Client.managed, progress: progress)
    }

    static func prepare(from file: URL?, at destination: URL,
                        progress: @MainActor @Sendable (Stage) -> Void) async throws -> URL {
        try Task.checkCancellation()
        let data: Data
        if let file {
            let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, info.fileSize == imageSize else {
                throw MicError("请选择完整的 usbip-0.1.0.dmg。")
            }
            data = try Data(contentsOf: file)
        } else {
            do { data = try await download(progress) }
            catch is URLError {
                try Task.checkCancellation()
                throw MicError("未能连接 GitHub。请重试，或选择已下载的客户端。")
            }
        }
        return try await install(data, at: destination, progress: progress)
    }

    static func install(_ data: Data, at destination: URL,
                        progress: @MainActor @Sendable (Stage) -> Void) async throws -> URL {
        await progress(.checking)
        try checkImage(data)
        try Task.checkCancellation()
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path), (try? await Client.verify(destination)) != nil {
            return destination
        }
        await progress(.preparing)
        let staged = parent.appendingPathComponent(".staging-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: staged) }
        try extract(data, to: staged)
        try Task.checkCancellation()
        await progress(.verifying)
        _ = try await Client.verify(staged)
        try Task.checkCancellation()
        // 在同一文件系统完成切换。修复时保留旧副本，配置失败不破坏原组件。
        if fm.fileExists(atPath: destination.path) {
            let backup = ".previous-\(UUID().uuidString)"
            _ = try fm.replaceItemAt(destination, withItemAt: staged, backupItemName: backup,
                                     options: [.withoutDeletingBackupItem, .usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: staged, to: destination)
        }
        return destination
    }

    private static func extract(_ data: Data, to target: URL) throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("MicOnDeck-\(UUID().uuidString)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let dmg = temp.appendingPathComponent("client.dmg")
        let mount = temp.appendingPathComponent("image")
        func mounted() -> Bool {
            var parent = stat(), volume = stat()
            return stat(temp.path, &parent) == 0 && stat(mount.path, &volume) == 0 && parent.st_dev != volume.st_dev
        }
        func eject() throws {
            try Client.check("/usr/sbin/diskutil", ["eject", mount.path], "未能卸载 USB 组件镜像，请在访达中推出。")
        }
        defer {
            if mounted() { try? eject() }
            // 禁止递归清理挂载目录，只有卸载后才移除空目录。
            if !mounted() {
                try? fm.removeItem(at: dmg)
                _ = rmdir(mount.path)
                _ = rmdir(temp.path)
            }
        }
        try data.write(to: dmg, options: .withoutOverwriting)
        try Task.checkCancellation()
        let error = "无法只读打开组件镜像，请检查磁盘空间后重试。"
        if #available(macOS 27, *) {
            try Client.check("/usr/sbin/diskutil", ["image", "attach", "--readOnly", "--nobrowse",
                                                    "--mountPoint", mount.path, dmg.path], error)
        } else {
            try Client.check("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, dmg.path], error)
        }
        guard mounted() else { throw MicError(error) }
        try Task.checkCancellation()
        try fm.copyItem(at: mount.appendingPathComponent("usbip.app"), to: target)
        try eject()
    }
}
