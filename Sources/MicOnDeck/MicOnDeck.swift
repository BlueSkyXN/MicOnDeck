// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

@main
@MainActor
enum MicOnDeck {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// 使用 AppKit 锚定菜单栏按钮，内容与设置均由 SwiftUI 渲染。
@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = DeckModel()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var choosing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        model.onPhaseChange = { [weak self] phase in self?.setSymbol(phase) }
        setSymbol(.off)
        popover.behavior = .transient
        popover.animates = false
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        if model.launchEnabled && model.helper != nil {
            model.start()
        } else if !model.loginEnabled || model.helper == nil {
            DispatchQueue.main.async { [weak self] in self?.showPanel() }
        }
    }

    private func setSymbol(_ phase: DeckModel.Phase) {
        let label = "MicOnDeck · " + phase.title
        item.button?.image = phase.mark.image()
        item.button?.toolTip = label
        item.button?.setAccessibilityLabel(label)
    }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil) } else { showPanel() }
    }

    private func showPanel() {
        guard let button = item.button, !choosing else { return }
        model.page = .main
        model.rescan()
        model.refresh()
        let host = NSHostingController(rootView: Panel(model: model) { [weak self] in
            self?.chooseClient()
        })
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func chooseClient() {
        choosing = true
        popover.performClose(nil)
        model.selectClient()
        choosing = false
        showPanel()
    }

    @objc private func sleep() { model.sleep() }
    @objc private func wake() { model.wake() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { showPanel() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.setup != nil else { return .terminateNow }
        Task {
            await model.finishSetupBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        model.stop()
    }
}
