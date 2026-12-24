// SPDX-License-Identifier: GPL-3.0-only
// 端到端冒烟检查。显式传入客户端时才接入，绝不选中或打开麦克风。
import Foundation
import MicCore

@main
enum DeviceCheck {
    @MainActor static func main() async {
        do { try await check() }
        catch {
            print("检查失败：\(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor private static func check() async throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-only" {
            _ = try await Client.verify(URL(fileURLWithPath: CommandLine.arguments[2]))
            print("USB 客户端文件、签名、权限和系统安全评估均通过。")
            return
        }
        let before = AudioInputs.read()
        print("Before: inputs=\(before.inputs.count) placeholder=\(before.hasPlaceholder) phone=\(before.phone != nil)")
        guard CommandLine.arguments.count != 1 else { return }
        guard CommandLine.arguments.count == 2 else { throw MicError("用法：DeviceCheck [usbip.app 路径]") }
        guard !before.hasPlaceholder else { throw MicError("请先停止已存在的模拟设备。") }
        let session = USBSession()
        defer { session.stop() }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        try await session.start(app: url)
        print("Attached: \(session.attached), loopback port \(session.port ?? 0)")
        var previous = before
        for _ in 0..<90 {
            let now = AudioInputs.read()
            if previous != now {
                print("Inputs: count=\(now.inputs.count) placeholder=\(now.hasPlaceholder) phone=\(now.phone != nil) usingPhone=\(now.phone?.running == true)")
                previous = now
            }
            if now.hasPlaceholder && now.phone != nil { break }
            guard session.attached else { throw MicError("客户端连接中断。") }
            try await Task.sleep(for: .seconds(1))
        }
        session.stop()
        for _ in 0..<30 {
            if !AudioInputs.read().hasPlaceholder { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        let after = AudioInputs.read()
        print("Released: placeholder=\(after.hasPlaceholder)")
        if after.hasPlaceholder { throw MicError("退出后仍有占位设备。") }
        guard previous.hasPlaceholder, previous.phone != nil else { throw MicError("90 秒内未同时检测到占位设备与 iPhone。") }
    }
}
