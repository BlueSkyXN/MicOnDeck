// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import MicCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DeckModel: ObservableObject {
    enum Phase: Equatable {
        case off, starting, waiting, ready, inUse, retrying, sleeping, failed

        var title: String {
            switch self {
            case .off: "尚未启用"
            case .starting: "正在准备"
            case .waiting: "正在等待 iPhone"
            case .ready: "iPhone 已就位"
            case .inUse: "iPhone 输入使用中"
            case .retrying: "正在恢复连接"
            case .sleeping: "已暂停"
            case .failed: "连接未完成"
            }
        }

        var mark: PhoneMark {
            switch self {
            case .off: .off
            case .starting, .waiting: .seeking
            case .ready: .ready
            case .inUse: .active
            case .retrying: .retry
            case .sleeping: .paused
            case .failed: .issue
            }
        }
    }

    @Published var page: Panel.Page = .main
    @Published private(set) var phase: Phase = .off {
        didSet { if oldValue != phase { onPhaseChange?(phase) } }
    }
    @Published private(set) var enabled = false
    @Published private(set) var audio = AudioInputs.read()
    @Published private(set) var helper: URL?
    @Published private(set) var setup: ClientInstaller.Stage?
    @Published private(set) var setupError: String?
    @Published private(set) var loginEnabled = false
    @Published private(set) var waitingLong = false
    @Published var message: String?
    @Published var settingsMessage: String?
    @Published var launchEnabled = UserDefaults.standard.bool(forKey: "startWhenOpened") {
        didSet { UserDefaults.standard.set(launchEnabled, forKey: "startWhenOpened") }
    }
    @Published var recover = UserDefaults.standard.object(forKey: "recover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(recover, forKey: "recover") }
    }
    @Published var autoSelect = UserDefaults.standard.bool(forKey: "selectWhenReady") {
        didSet {
            UserDefaults.standard.set(autoSelect, forKey: "selectWhenReady")
            if autoSelect { refresh() }
        }
    }

    var onPhaseChange: ((Phase) -> Void)?
    private var session: USBSession?
    private var work: Task<Void, Never>?
    private var setupTask: Task<Void, Never>?
    private var revision = 0
    private var retry = 0
    private var started = Date()
    private var previousUID: String?
    private var chosenUID: String?
    private var attemptedUID: String?
    private var lastFallback: String?
    private var suspended = false

    init() {
        rescan()
        refreshLogin()
    }

    var isEmbedded: Bool { helper?.standardizedFileURL.path == Client.embedded.standardizedFileURL.path }
    var defaultIsPhone: Bool { audio.current?.isPhone == true }
    var placeholderName: String { audio.inputs.first(where: \.isPlaceholder)?.name ?? "未接入" }
    var port: UInt16? { session?.port }
    var connected: Bool { session?.attached == true }
    var canSelect: Bool { audio.phone != nil && !defaultIsPhone && (phase == .ready || phase == .inUse) }

    var detail: String {
        switch phase {
        case .off: return "锁定附近的 iPhone，保持两台设备的 Wi-Fi 和蓝牙开启。"
        case .starting: return "正在校验客户端并接入本机模拟设备。"
        case .waiting: return waitingLong
            ? "请锁定附近的 iPhone，确认 Wi-Fi、蓝牙及连续互通相机已开启。"
            : "请锁定 iPhone 并靠近 Mac，等待系统识别。"
        case .ready:
            if defaultIsPhone { return "已设为系统输入，使用麦克风的 App 可以开始收音。" }
            return "可在会议或录音 App 中选择 iPhone。"
        case .inUse: return "有应用正在使用 iPhone 输入。"
        case .retrying: return "客户端连接中断，正在尝试第 \(retry) 次恢复。"
        case .sleeping: return "Mac 唤醒后将重新检查设备。"
        case .failed: return message ?? "请检查客户端，再试一次。"
        }
    }

    func rescan() {
        if !enabled && setup == nil {
            helper = Client.locate(custom: UserDefaults.standard.url(forKey: "clientLocation"))
        }
    }

    func start() {
        guard !enabled, setup == nil else { return }
        setupError = nil
        rescan()
        guard helper != nil else { return }
        audio = AudioInputs.read()
        guard !audio.hasPlaceholder else {
            message = "已发现另一个 MicOnDeck 模拟设备，请先关闭原来的会话再试。"
            phase = .failed
            return
        }
        previousUID = audio.current.flatMap { $0.isPlaceholder ? nil : $0.uid }
        chosenUID = nil
        message = nil
        retry = 0
        enabled = true
        connect()
    }

    func reconnect() {
        if !enabled { start(); return }
        retry = 0
        message = nil
        connect(after: 0.5)
    }

    private func release() {
        revision += 1
        work?.cancel()
        work = nil
        session?.onDisconnect = nil
        session?.stop()
        session = nil
    }

    private func connect(after delay: Double = 0) {
        guard enabled, !suspended, let helper else { return }
        release()
        let epoch = revision
        phase = retry > 0 ? .retrying : .starting
        waitingLong = false
        lastFallback = nil
        attemptedUID = nil
        work = Task { [weak self] in
            guard let self else { return }
            do {
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                guard epoch == revision else { return }
                let connection = USBSession()
                session = connection
                connection.onDisconnect = { [weak self] in
                    self?.lost(epoch, "USB 客户端已停止。请检查 usbip.app 后重试。")
                }
                try await connection.start(app: helper)
                guard epoch == revision else { return }
                started = Date()
                while epoch == revision && !Task.isCancelled {
                    refresh()
                    if epoch != revision { break }
                    try await Task.sleep(for: .seconds(1.5))
                }
            } catch {
                guard epoch == revision && !Task.isCancelled else { return }
                fail(error.localizedDescription)
            }
        }
    }

    private func lost(_ epoch: Int, _ reason: String) {
        guard epoch == revision, enabled, !suspended else { return }
        guard recover, retry < 3 else { fail(reason); return }
        retry += 1
        connect(after: [2.0, 5.0, 12.0][retry - 1])
    }

    private func fail(_ detail: String) {
        stop()
        message = detail
        phase = .failed
    }

    func refresh() {
        let now = AudioInputs.read()
        if audio != now { audio = now }
        guard enabled, connected, !suspended else { return }
        let elapsed = Date().timeIntervalSince(started)
        if !now.hasPlaceholder {
            if elapsed > 12 {
                lost(revision, "系统未识别模拟音频输入。请检查其他 USB 模拟程序是否正在运行。")
            } else if phase != .starting { phase = .starting }
            return
        }
        if elapsed > 30 { retry = 0 }
        if let real = now.current, !real.isPhone && !real.isPlaceholder {
            previousUID = real.uid
            chosenUID = nil
        }
        if let device = now.fallback(previousUID: previousUID, autoSelect: autoSelect),
           lastFallback != device.uid {
            lastFallback = device.uid
            if device.isPhone { selectPhone() }
            else {
                do { try AudioInputs.select(device) }
                catch { message = error.localizedDescription }
            }
        }
        if let phone = now.phone {
            let next: Phase = phone.running ? .inUse : .ready
            if phase != next { phase = next }
            if autoSelect && now.current == nil && attemptedUID != phone.uid { selectPhone() }
        } else {
            if phase != .waiting { phase = .waiting }
            if waitingLong != (elapsed >= 30) { waitingLong = elapsed >= 30 }
            attemptedUID = nil
        }
    }

    func selectPhone() {
        let now = AudioInputs.read()
        guard enabled, connected, now.hasPlaceholder, let phone = now.phone else { return }
        attemptedUID = phone.uid
        if let current = now.current, !current.isPlaceholder && !current.isPhone {
            previousUID = current.uid
        }
        do {
            try AudioInputs.select(phone)
            message = nil
            chosenUID = phone.uid
            audio = AudioInputs.read()
        } catch { message = error.localizedDescription }
    }

    func stop() {
        let now = AudioInputs.read()
        if enabled, let previousUID, let current = now.current,
           current.isPlaceholder || current.uid == chosenUID,
           let previous = now.inputs.first(where: { $0.uid == previousUID && !$0.isPlaceholder && !$0.isPhone }) {
            do { try AudioInputs.select(previous) }
            catch { message = error.localizedDescription }
        }
        enabled = false
        release()
        previousUID = nil
        chosenUID = nil
        phase = .off
        audio = AudioInputs.read()
    }

    func sleep() {
        suspended = true
        if enabled { release(); phase = .sleeping }
    }

    func wake() {
        suspended = false
        if enabled { reconnect() }
    }

    func selectClient() {
        guard setup == nil, !enabled else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 usbip.app 或官方镜像"
        panel.prompt = "校验并使用"
        panel.allowedContentTypes = [.applicationBundle, .diskImage]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { prepareClient(from: url) }
    }

    func prepareClient(from source: URL? = nil) {
        guard !enabled, setup == nil else { return }
        page = .main
        setupError = nil
        setup = source == nil ? .downloading(0) : .checking
        setupTask = Task { [weak self] in
            guard let self else { return }
            defer { setup = nil; setupTask = nil }
            do {
                let url: URL
                if let source, source.pathExtension.lowercased() == "app" {
                    setup = .verifying
                    _ = try await Client.verify(source)
                    url = source
                } else {
                    url = try await ClientInstaller.prepare(from: source) { [weak self] in self?.setup = $0 }
                }
                try Task.checkCancellation()
                if url == Client.managed { UserDefaults.standard.removeObject(forKey: "clientLocation") }
                else { UserDefaults.standard.set(url, forKey: "clientLocation") }
                helper = url
                message = nil
                phase = .off
            } catch is CancellationError {
                // 取消保持原来的组件选择。
            } catch {
                setupError = error.localizedDescription
            }
        }
    }

    func cancelSetup() { setupTask?.cancel() }

    func finishSetupBeforeQuitting() async {
        setupTask?.cancel()
        await setupTask?.value
    }

    func refreshLogin() {
        loginEnabled = SMAppService.mainApp.status == .enabled
    }

    func setLogin(_ on: Bool) {
        settingsMessage = nil
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                settingsMessage = "请前往「系统设置 → 通用 → 登录项与扩展」允许登录时打开。"
            }
        } catch {
            settingsMessage = "登录项变更失败。请将应用移入「应用程序」后重试。"
        }
        refreshLogin()
    }

    func openSound() {
        let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!
        if !NSWorkspace.shared.open(url) { message = "请在「系统设置 → 声效」中查看输入设备。" }
    }
}
