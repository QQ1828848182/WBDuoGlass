//
//  ContentView.swift
//  WBDuoGlass — 微博液态玻璃开关
//

import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var model: AppModel

    @State private var showDiagnostics = false
    @State private var showGroupEditor = false
    @State private var groupDraft = ""
    @State private var pendingRestore: String?

    private let accent = Color(red: 1.0, green: 0.51, blue: 0.0)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    statusCard
                    switchesCard
                    backupCard
                    tipsCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("微博玻璃")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        groupDraft = model.groupOverride
                        showGroupEditor = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("App Group 设置")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showDiagnostics = true
                    } label: {
                        Image(systemName: "stethoscope")
                    }
                    .accessibilityLabel("诊断")
                    Button {
                        Task { await model.bootstrap() }
                    } label: {
                        if model.busy {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(model.busy)
                    .accessibilityLabel("重新检测")
                }
            }
            .task {
                if !model.sandboxReady && !model.busy {
                    await model.bootstrap()
                }
            }
            .refreshable { await model.bootstrap() }
        }
        .tint(accent)
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView(text: model.diagnosticsText())
        }
        .sheet(isPresented: $showGroupEditor) {
            groupEditor
        }
        .alert("提示", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
        .alert("还原备份", isPresented: Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        )) {
            Button("取消", role: .cancel) { pendingRestore = nil }
            Button("还原", role: .destructive) {
                if let name = pendingRestore {
                    pendingRestore = nil
                    Task { await model.restoreBackup(name) }
                }
            }
        } message: {
            Text("将用「\(pendingRestore ?? "")」覆盖当前的 AB 配置与 com.sina.weibo.plist。")
        }
    }

    // MARK: - 头部

    private var headerCard: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [accent, Color(red: 0.85, green: 0.33, blue: 0.0)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 58, height: 58)
                .overlay(
                    Image(systemName: "sparkles")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                )
                .shadow(color: accent.opacity(0.35), radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text("微博液态玻璃")
                    .font(.title3.weight(.bold))
                Text("改本地 AB 缓存 · 不注入 · 不重签")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(model.systemDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 状态

    private var statusCard: some View {
        VStack(spacing: 0) {
            statusRow(icon: "shield.lefthalf.filled",
                      iconColor: model.sandboxReady ? .green : .orange,
                      title: "沙盒",
                      value: model.statusLine)
            Divider().padding(.leading, 42)
            statusRow(icon: "internaldrive",
                      iconColor: .blue,
                      title: "微博容器",
                      value: model.containerPath.map(Self.shortContainer) ?? "未定位")
            Divider().padding(.leading, 42)
            statusRow(icon: "square.stack.3d.up",
                      iconColor: .indigo,
                      title: "App Group",
                      value: model.groupName ?? "未解析（签名里没有可用的 Group）")
            Divider().padding(.leading, 42)
            statusRow(icon: "person.2",
                      iconColor: .purple,
                      title: "账号",
                      value: model.accounts.isEmpty ? "无" : model.accounts.joined(separator: " / "))
            Divider().padding(.leading, 42)
            statusRow(icon: model.cacheLocked ? "lock.fill" : "lock.open",
                      iconColor: model.cacheLocked ? .orange : .teal,
                      title: "缓存锁",
                      value: model.cacheLocked ? "已锁定（服务端配置不会回写）" : "未锁定")
        }
        .padding(.vertical, 4)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func statusRow(icon: String, iconColor: Color, title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 26, height: 26)
                .background(iconColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(value)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private static func shortContainer(_ path: String) -> String {
        guard let range = path.range(of: "Application/") else { return path }
        let rest = String(path[range.upperBound...])
        let uuid = rest.split(separator: "/").first.map(String.init) ?? rest
        return "应用容器 · " + String(uuid.prefix(8)) + "…"
    }

    // MARK: - 开关

    private var switchesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("液态玻璃实验")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 14)

            switchRow(.liquidTab, primary: true)

            Divider().padding(.leading, 16)

            switchRow(.glassSearch)
            Divider().padding(.leading, 16)
            switchRow(.glassHeight)

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("写入后锁定缓存")
                        .font(.subheadline.weight(.medium))
                    Text("防止微博启动时用服务端下发的旧配置覆盖修改")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { model.lockAfterWrite },
                    set: { model.setLockAfterWrite($0) }
                ))
                    .labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if model.cacheLocked {
                Button {
                    Task { await model.unlockCache() }
                } label: {
                    Label("解锁缓存（恢复微博正常同步）", systemImage: "lock.open")
                        .font(.footnote.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func switchRow(_ key: GlassKey, primary: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(key.title)
                        .font(primary ? .headline : .subheadline.weight(.medium))
                    if primary {
                        Text("主开关")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.12), in: Capsule())
                    }
                }
                Text(key.note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(model.valueDetail(for: key))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { model.isOn(key) },
                set: { newValue in Task { await model.setSwitch(key, on: newValue) } }
            ))
                .labelsHidden()
                .disabled(model.busy || !model.sandboxReady)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, primary ? 14 : 11)
    }

    // MARK: - 备份

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("备份")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await model.backupNow() }
                } label: {
                    Label("立即备份", systemImage: "square.and.arrow.down")
                        .font(.footnote.weight(.semibold))
                }
                .disabled(!model.sandboxReady || model.busy)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            if model.backups.isEmpty {
                Text("还没有备份。首次写入前建议先备份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            } else {
                ForEach(model.backups.prefix(5)) { item in
                    HStack {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(.caption.monospaced())
                            Text(item.sizeText)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("还原") { pendingRestore = item.name }
                            .font(.caption.weight(.semibold))
                            .disabled(model.busy)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
        }
        .padding(.bottom, 8)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 提示

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("使用前请彻底退出微博", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            Text("""
            1. 微博的液态玻璃由服务端 AB 实验控制：本工具改的是本地落盘的实验缓存（WBAB2 / Alchemy），相当于绕过灰度。
            2. 需要 iOS 26+，且微博 iOS 端已实现液态玻璃渲染；账号不在灰度名单时，本地写 true 只是一次尝试。
            3. 写入前请上滑结束微博进程；写入后默认锁定 plist。确认生效后可以解锁，让微博恢复正常同步。
            4. 关闭开关会还原到第一次修改前的原始值；原本不存在的键会被删除。
            """)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - App Group 设置

    private var groupEditor: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("group.com.example.wbduoglass", text: $groupDraft)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("手动指定 App Group")
                } footer: {
                    Text("签名工具改写了 Group 时在这里填实际值；留空恢复自动识别。")
                }
                Section {
                    Button("保存并重新检测") {
                        model.saveGroupOverride(groupDraft)
                        showGroupEditor = false
                    }
                    .disabled(model.busy)
                }
            }
            .navigationTitle("App Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showGroupEditor = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 诊断页

struct DiagnosticsView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .navigationTitle("诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
        }
    }
}