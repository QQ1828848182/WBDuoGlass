//
//  ContentView.swift
//  WBDuoGlass — 微博液态玻璃开关
//

import SwiftUI
import UIKit

private let wbAccent = Color(red: 1.0, green: 0.47, blue: 0.0)

// MARK: - 通用卡片

private struct WBCard<Content: View>: View {
    var padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(0.04), radius: 14, y: 6)
            )
    }
}

private struct WBSectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel

    @State private var showDiagnostics = false
    @State private var showGroupEditor = false
    @State private var groupDraft = ""
    @State private var pendingRestore: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        heroCard
                        statusCard
                        switchSection
                        backupCard
                        tipsCard
                        footer
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        groupDraft = model.groupOverride
                        showGroupEditor = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(wbAccent)
                    }
                    .accessibilityLabel("App Group 设置")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showDiagnostics = true
                    } label: {
                        Image(systemName: "stethoscope")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(wbAccent)
                    }
                    .accessibilityLabel("诊断")
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task { await model.bootstrap() }
                    } label: {
                        if model.busy {
                            ProgressView().tint(wbAccent)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(wbAccent)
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
        .tint(wbAccent)
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView(text: model.diagnosticsText())
        }
        .sheet(isPresented: $showGroupEditor) { groupEditor }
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
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.keyStates)
        .animation(.easeInOut(duration: 0.25), value: model.cacheLocked)
    }

    // MARK: - Hero

    private var heroCard: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.05),
                                                 Color(red: 0.86, green: 0.30, blue: 0.0)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 64, height: 64)
                    .shadow(color: wbAccent.opacity(0.35), radius: 12, y: 6)
                Image(systemName: "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("微博液态玻璃")
                    .font(.title3.weight(.bold))
                Text("改本地 AB 缓存 · 不注入 · 不重签")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.sandboxReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(model.sandboxReady ? "已连接" : "未连接")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("· v\(appVersion)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                LinearGradient(colors: [wbAccent.opacity(0.16), wbAccent.opacity(0.02)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .shadow(color: .black.opacity(0.05), radius: 16, y: 8)
        )
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    // MARK: - 状态

    private var statusCard: some View {
        WBCard(padding: 14) {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    statTile(icon: "shield.lefthalf.filled",
                             color: model.sandboxReady ? .green : .orange,
                             title: "沙盒",
                             value: model.sandboxReady ? "已连接" : "未连接")
                    statTile(icon: "person.2.fill",
                             color: .purple,
                             title: "账号",
                             value: model.accounts.isEmpty ? "无" : "\(model.accounts.count) 个")
                    statTile(icon: model.cacheLocked ? "lock.fill" : "lock.open.fill",
                             color: model.cacheLocked ? .orange : .teal,
                             title: "缓存",
                             value: model.cacheLocked ? "已锁" : "未锁")
                }

                Divider()

                VStack(spacing: 9) {
                    infoRow(icon: "internaldrive.fill", color: .blue,
                            title: "微博容器",
                            value: model.containerPath.map(Self.shortContainer) ?? "未定位")
                    infoRow(icon: "square.stack.3d.up.fill", color: .indigo,
                            title: "App Group",
                            value: model.groupName ?? "未解析")
                    infoRow(icon: "person.text.rectangle",
                            color: .secondary,
                            title: "账号列表",
                            value: model.accounts.isEmpty ? "无" : model.accounts.joined(separator: " / "))
                }
            }
        }
    }

    private func statTile(icon: String, color: Color, title: String, value: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(value)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func infoRow(icon: String, color: Color, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private static func shortContainer(_ path: String) -> String {
        guard let range = path.range(of: "Application/") else { return path }
        let rest = String(path[range.upperBound...])
        let uuid = rest.split(separator: "/").first.map(String.init) ?? rest
        return String(uuid.prefix(8)) + "…"
    }

    // MARK: - 开关

    private var switchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            WBSectionTitle(text: "液态玻璃实验")

            WBCard(padding: 0) {
                VStack(spacing: 0) {
                    primarySwitchRow(.liquidTab)
                    Divider().padding(.leading, 60)
                    subSwitchRow(.glassSearch)
                    Divider().padding(.leading, 60)
                    subSwitchRow(.glassHeight)
                    Divider().padding(.leading, 60)
                    lockRow
                }
            }
        }
    }

    private func primarySwitchRow(_ key: GlassKey) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [wbAccent.opacity(0.95), wbAccent.opacity(0.7)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                Image(systemName: "sparkles")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(key.title).font(.headline)
                    Text("主开关")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(wbAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(wbAccent.opacity(0.12), in: Capsule())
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
            Toggle("", isOn: binding(for: key))
                .labelsHidden()
                .disabled(!model.sandboxReady || model.busy)
        }
        .padding(16)
    }

    private func subSwitchRow(_ key: GlassKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: key == .glassSearch ? "magnifyingglass" : "rectangle.compress.vertical")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(wbAccent)
                .frame(width: 32, height: 32)
                .background(wbAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(key.title).font(.subheadline.weight(.medium))
                Text(key.note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: binding(for: key))
                .labelsHidden()
                .disabled(!model.sandboxReady || model.busy)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var lockRow: some View {
        HStack(spacing: 12) {
            Image(systemName: model.lockAfterWrite ? "lock.fill" : "lock.open")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 32, height: 32)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("写入后锁定缓存").font(.subheadline.weight(.medium))
                Text("防止微博启动时用服务端旧配置覆盖修改")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { model.lockAfterWrite },
                set: { model.setLockAfterWrite($0) }
            ))
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func binding(for key: GlassKey) -> Binding<Bool> {
        Binding(
            get: { model.isOn(key) },
            set: { newValue in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await model.setSwitch(key, on: newValue) }
            }
        )
    }

    // MARK: - 备份

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("备份")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task { await model.backupNow() }
                } label: {
                    Label("立即备份", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(wbAccent.opacity(0.12), in: Capsule())
                        .foregroundStyle(wbAccent)
                }
                .disabled(!model.sandboxReady || model.busy)
            }

            WBCard(padding: 0) {
                if model.backups.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "tray")
                            .foregroundStyle(.tertiary)
                        Text("还没有备份。首次写入前建议先备份。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(model.backups.prefix(4).enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Divider().padding(.leading, 48) }
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(Color(.tertiarySystemGroupedBackground),
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name).font(.caption.monospaced())
                                    Text(item.sizeText)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button("还原") { pendingRestore = item.name }
                                    .font(.caption.weight(.semibold))
                                    .disabled(model.busy)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 提示

    private var tipsCard: some View {
        WBCard(padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                Label("使用前请彻底退出微博", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
                tipLine("1", "开 = 写入 true；关 = 按第一次修改前的快照精确还原。")
                tipLine("2", "写入后默认锁定 plist，确认生效后可点缓存「解锁」恢复同步。")
                tipLine("3", "需要 iOS 26+；账号未灰度时，本地写 true 只是一次尝试。")
            }
        }
    }

    private func tipLine(_ no: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(no)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)
                .background(Color(.tertiarySystemGroupedBackground), in: Circle())
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        Text("微博实验键名随版本变化，升级后可能失效 · GPL-3.0")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
    }

    // MARK: - App Group 设置

    private var groupEditor: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("group.com.example.wbduoglass", text: $groupDraft)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))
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
                Section {
                    Button("查看诊断") {
                        showGroupEditor = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            showDiagnostics = true
                        }
                    }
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
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 诊断页

struct DiagnosticsView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                ScrollView {
                    Text(text)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(14)
                }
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
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
        }
    }
}