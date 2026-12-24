// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import MicCore

struct Panel: View {
    @ObservedObject var model: DeckModel
    let choose: () -> Void
    enum Page: String { case main = "MicOnDeck", settings = "设置", diagnostic = "设备诊断" }
    @Environment(\.colorScheme) private var scheme
    private var accent: Color {
        switch model.phase {
        case .ready, .inUse: .teal
        case .failed: .orange
        case .off: .secondary
        default: .blue
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                if model.page == .main {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 31, height: 31)
                        .accessibilityHidden(true)
                } else {
                    iconButton("chevron.left", "返回") { model.page = .main }
                }
                Text(model.page.rawValue).font(.system(size: 15, weight: .semibold))
                Spacer()
                if model.page == .main {
                    iconButton("stethoscope", "设备诊断") { model.refresh(); model.page = .diagnostic }
                    iconButton("gearshape", "设置") { model.refreshLogin(); model.page = .settings }
                } else {
                    Text("MicOnDeck").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(height: 33)
            .padding(.horizontal, 15).padding(.vertical, 10)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                switch model.page {
                case .main: home
                case .settings: preferences
                case .diagnostic: diagnostics
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(17)
            Divider()
            HStack {
                Button { model.openSound() } label: { Label("声效设置", systemImage: "slider.horizontal.3") }
                Spacer()
                Button("退出 MicOnDeck") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.plain).font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(width: 350)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.rescan(); model.refresh() }
    }

    @ViewBuilder private var home: some View {
        if let stage = model.setup {
            setupProgress(stage)
        } else if model.helper == nil {
            setupIntro
        } else {
            HStack(spacing: 12) {
                Image(nsImage: model.phase.mark.image(side: 25))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44).background(accent.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.phase.title).font(.system(size: 16, weight: .semibold))
                    Text("iPhone 无线麦克风").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Toggle("启用无线麦克风", isOn: Binding(get: { model.enabled },
                    set: { $0 ? model.start() : model.stop() }))
                    .toggleStyle(.switch).labelsHidden()
                    .accessibilityLabel("启用无线麦克风")
            }
            Text(model.detail).font(.callout).foregroundStyle(.secondary).lineSpacing(2)
            if model.enabled {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 9) {
                        Image(systemName: "iphone").font(.system(size: 19))
                            .foregroundStyle(model.audio.phone == nil ? Color.secondary : Color.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.audio.phone?.displayName ?? "等待系统列出设备")
                                .lineLimit(2).fontWeight(.medium).minimumScaleFactor(0.92)
                            if model.defaultIsPhone {
                                Label("系统默认输入", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.teal).font(.caption)
                            } else {
                                Text(model.audio.current?.isPlaceholder == true
                                    ? "当前输入是静音占位设备" : "当前输入：\(model.audio.current?.displayName ?? "无")")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        if model.phase == .starting || model.phase == .waiting || model.phase == .retrying {
                            ProgressView().controlSize(.small)
                        }
                    }
                    if model.canSelect {
                        Button { model.selectPhone() } label: {
                            Text("将 iPhone 设为系统输入").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
                .padding(13)
                .background(.primary.opacity(scheme == .dark ? 0.085 : 0.045), in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Label(model.audio.hasPlaceholder ? "模拟设备已接入" : "准备模拟设备",
                          systemImage: model.audio.hasPlaceholder ? "checkmark.circle" : "circle.dotted")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("重新连接") { model.reconnect() }.controlSize(.small)
                }
            } else if model.phase == .failed {
                HStack {
                    if !model.isEmbedded {
                        Button("选择组件…", action: choose)
                        Button("重新下载") { model.prepareClient() }
                    }
                    Spacer()
                    Button("重试") { model.start() }.buttonStyle(.borderedProminent)
                }
            } else {
                Label {
                    Text("待命时不采集声音。启用后，在会议或录音 App 中选择 iPhone 即可收音。")
                        .font(.callout).lineSpacing(2)
                } icon: {
                    Image(systemName: "hand.raised.fill").foregroundStyle(Color.accentColor)
                }
                .padding(12).background(Color.accentColor.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
            }
            if let error = model.setupError {
                Text(error).font(.callout).foregroundStyle(.orange)
            }
            if let message = model.message, model.phase != .failed {
                Text(message).font(.callout).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var setupIntro: some View {
        HStack(spacing: 12) {
            statusSymbol("shippingbox", color: .blue)
            VStack(alignment: .leading, spacing: 3) {
                Text("准备无线连接组件").font(.headline)
                Text("usbip-macos 0.1.0  ·  3.5 MB").font(.callout).foregroundStyle(.secondary)
            }
        }
        Text("首次使用需要从 GitHub 下载原作者的签名组件。校验通过后保存到当前用户目录，无需单独启动。")
            .font(.callout).foregroundStyle(.secondary).lineSpacing(2)
        if let error = model.setupError { Text(error).font(.callout).foregroundStyle(.orange) }
        Button { model.prepareClient() } label: {
            Label(model.setupError == nil ? "下载并配置" : "重新下载并配置", systemImage: "arrow.down.circle")
                .frame(maxWidth: .infinity)
        }.controlSize(.large).buttonStyle(.borderedProminent)
        HStack {
            Button("选择已有 App 或 DMG…", action: choose).buttonStyle(.link)
            Spacer()
            Link("查看来源 ↗", destination: Client.release)
        }.font(.callout)
    }

    @ViewBuilder private func setupProgress(_ stage: ClientInstaller.Stage) -> some View {
        HStack(spacing: 10) {
            statusSymbol("shippingbox", color: .blue)
            switch stage {
            case .downloading(let percent): Text("正在下载组件  \(percent)%")
            case .checking: Text("正在校验文件")
            case .preparing: Text("正在提取组件")
            case .verifying: Text("正在验证签名和系统授权")
            }
        }.font(.headline)
        if case .downloading(let percent) = stage {
            ProgressView(value: Double(percent), total: 100)
        } else {
            ProgressView().progressViewStyle(.linear)
        }
        HStack {
            Text("配置完成后再开启无线输入。").foregroundStyle(.secondary)
            Spacer()
            Button("取消") { model.cancelSetup() }
        }.font(.callout)
    }

    @ViewBuilder private var preferences: some View {
        Toggle("登录时打开 MicOnDeck", isOn: Binding(get: { model.loginEnabled }, set: model.setLogin))
        if let msg = model.settingsMessage { Text(msg).font(.caption).foregroundStyle(.orange) }
        Toggle("启动时自动启用无线麦克风", isOn: $model.launchEnabled)
        Toggle("连接中断时自动重试", isOn: $model.recover)
        Divider()
        Toggle("没有其他输入时自动选用 iPhone", isOn: $model.autoSelect)
        Text("保留已选中的耳机或外接麦克风。开启后，使用系统默认输入的应用可能会立即切换到 iPhone。")
            .font(.caption).foregroundStyle(.secondary).lineSpacing(2)
        Divider()
        HStack {
            Text("USB 连接组件").fontWeight(.medium)
            Spacer()
            if model.isEmbedded {
                Text("内置 · 0.1.0").foregroundStyle(.secondary)
            } else {
                Button("选择 App 或 DMG…", action: choose).disabled(model.enabled || model.setup != nil)
            }
        }
        if model.isEmbedded {
            Text("离线版已包含签名组件，随应用一起移除。").font(.caption).foregroundStyle(.secondary)
        } else if let url = model.helper {
            Text(url.path(percentEncoded: false)).font(.caption).lineLimit(3)
                .truncationMode(.middle).foregroundStyle(.secondary).textSelection(.enabled)
        } else { Link("查看组件来源 ↗", destination: Client.release) }
        Text("MicOnDeck  \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版")  ·  GPL-3.0-only")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var diagnostics: some View {
        Group {
            diagnosticRow("无线麦克风", value: model.phase.title)
            diagnosticRow("本机 USB/IP", value: model.port.map { "127.0.0.1:\($0)" } ?? "已停止")
            diagnosticRow("客户端", value: model.connected ? "已校验并接入" : (model.helper == nil ? "未配置" : "未接入"))
            diagnosticRow("模拟输入", value: model.placeholderName)
            diagnosticRow("连续互通", value: model.audio.phone == nil ? "未发现" : "已发现")
            diagnosticRow("默认输入", value: model.audio.current?.displayName ?? "无")
        }.font(.callout).multilineTextAlignment(.trailing)
        Divider()
        Text("MicOnDeck (Silent) 是静音占位设备。若没有声音，请在应用中选择 iPhone 的麦克风。")
            .font(.callout).foregroundStyle(.secondary).lineSpacing(2)
        HStack {
            Link("Apple 使用说明 ↗", destination: URL(string: "https://support.apple.com/zh-cn/102546")!)
            Spacer()
            Button("刷新") { model.rescan(); model.refresh() }
        }
    }

    private func diagnosticRow(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 0)
            Text(value).lineLimit(2).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    private func iconButton(_ image: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 15)).frame(width: 25, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func statusSymbol(_ name: String, color: Color) -> some View {
        Image(systemName: name).font(.system(size: 21, weight: .medium)).foregroundStyle(color)
            .frame(width: 44, height: 44).background(color.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }
}
