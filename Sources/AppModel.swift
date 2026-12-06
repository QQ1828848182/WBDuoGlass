//
//  AppModel.swift
//  WBDuoGlass — 微博液态玻璃开关
//
//  微博没有像微信那样的本地 UserDefaults 开关，液态玻璃由服务端 AB 实验下发，
//  落盘在 Library/Preferences 的 WBAB2GlobalConfiguration.plist、
//  <uid>_WBAB2Configuration.plist 和 com.sina.weibo.plist 的 Alchemy 会话里。
//  本工具通过 worse_query 沙盒逃逸读写这些 plist。
//

import Foundation
import Combine

/// 可控的三个微博 AB 实验键。
enum GlassKey: String, CaseIterable, Identifiable, Sendable {
    case liquidTab = "p_current_liquidGlass_tab_enable"
    case glassSearch = "p_feed_detail_dyna_bottom_bar_glass_search_enable"
    case glassHeight = "p_enable_feed_detail_glass_height"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquidTab: return "液态玻璃底栏"
        case .glassSearch: return "详情页玻璃搜索"
        case .glassHeight: return "详情页玻璃高度"
        }
    }

    var note: String {
        switch self {
        case .liquidTab:
            return "主开关：底栏、返回控件等是否走悬浮玻璃样式。"
        case .glassSearch:
            return "详情页动态底栏的玻璃搜索入口。"
        case .glassHeight:
            return "详情页玻璃高度实验。"
        }
    }

    var isPrimary: Bool { self == .liquidTab }
}

/// 一份备份的展示信息。
struct BackupInfo: Identifiable, Sendable {
    let name: String
    let size: Int64
    var id: String { name }

    var sizeText: String {
        size > 1_048_576 ? String(format: "%.1f MB", Double(size) / 1_048_576)
                         : String(format: "%.0f KB", Double(size) / 1024)
    }
}

@MainActor
final class AppModel: ObservableObject {
    // 环境
    @Published var systemDescription = ""
    @Published var sandboxReady = false
    @Published var containerPath: String?
    @Published var prefsPath: String?
    @Published var accounts: [String] = []
    @Published var groupName: String?

    // 开关状态
    @Published var keyStates: [String: Bool] = [:]
    @Published var valuesByFile: [String: [String: String]] = [:]

    // 缓存锁 / 备份 / 日志
    @Published var lockAfterWrite: Bool
    @Published var cacheLocked = false
    @Published var backups: [BackupInfo] = []
    @Published var busy = false
    @Published var log = ""
    @Published var lastError: String?

    private let defaults = UserDefaults.standard
    private let kLockAfterWrite = "wbduoglass.lockAfterWrite"

    init() {
        let info = ProcessInfo.processInfo
        systemDescription = "\(info.operatingSystemVersionString) · \(Self.deviceModel()) · v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")"
        let saved = defaults.object(forKey: kLockAfterWrite)
        lockAfterWrite = saved == nil ? true : defaults.bool(forKey: kLockAfterWrite)
        refreshBackups()
    }

    private static func deviceModel() -> String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }

    // MARK: - 日志

    func appendLog(_ text: String) {
        if !log.isEmpty { log += "\n" }
        log += text
    }

    private func appendSection(_ title: String, _ body: String) {
        appendLog("── \(title) ──")
        appendLog(body.isEmpty ? "(空)" : body)
    }

    func clearLog() {
        log = ""
        lastError = nil
    }

    var statusLine: String {
        if busy { return "正在检测…" }
        if !sandboxReady { return lastError ?? "尚未连接" }
        return "已连接 · \(accounts.count) 个账号"
    }

    // MARK: - 环境检测

    func bootstrap() async {
        guard !busy else { return }
        busy = true
        appendLog("开始检测环境…")
        WBLaunchLog.append("bootstrap start")

        let snapshot = await Task.detached { () -> (String?, String, [String], String, String?) in
            var prefsDiag: NSString?
            let dirs = WBPreferencesDirectories(&prefsDiag)
            let prefs = dirs.first
            WBLaunchLog.append("container probe done: " + (prefs ?? "nil"))
            let accounts = prefs.map { WBABStore.accounts(inPreferences: $0) } ?? []
            return (prefs, prefsDiag as String? ?? "", accounts, "", WBResolvedAppGroup())
        }.value

        prefsPath = snapshot.0
        containerPath = snapshot.0?.components(separatedBy: "Library/Preferences").first
        groupName = snapshot.4
        accounts = snapshot.2

        if let prefs = snapshot.0 {
            await reloadStates(prefs: prefs, quiet: true)
            appendSection("偏好目录", snapshot.1)
            sandboxReady = true
            lastError = nil
        } else {
            sandboxReady = false
            appendSection("定位失败", snapshot.1)
            lastError = "没有找到微博的 Preferences 目录"
        }
        WBLaunchLog.append("bootstrap done: prefs=" + (snapshot.0 ?? "nil"))
        refreshBackups()
        busy = false
    }

    /// 读取开关与缓存锁状态。
    func reloadStates(prefs: String, quiet: Bool = false) async {
        let values = await Task.detached { () -> ([String: Bool], [String: [String: String]]) in
            var states: [String: Bool] = [:]
            var byFile: [String: [String: String]] = [:]
            for key in GlassKey.allCases {
                states[key.rawValue] = WBABStore.isKey(on: key.rawValue, inPreferences: prefs)
                byFile[key.rawValue] = WBABStore.values(forKey: key.rawValue, inPreferences: prefs)
            }
            return (states, byFile)
        }.value
        keyStates = values.0
        valuesByFile = values.1
        cacheLocked = WBABStore.isLocked(prefs)
        if !quiet {
            appendLog("状态已刷新")
        }
    }

    func isOn(_ key: GlassKey) -> Bool { keyStates[key.rawValue] ?? false }

    func valueDetail(for key: GlassKey) -> String {
        let dict = valuesByFile[key.rawValue] ?? [:]
        guard !dict.isEmpty else { return "未读取" }
        return dict.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " · ")
    }

    // MARK: - 写入

    func setSwitch(_ key: GlassKey, on: Bool) async {
        guard let prefs = prefsPath else {
            lastError = "未定位微博容器"
            return
        }
        if WBABStore.weiboRunning() {
            lastError = "微博正在运行，请先彻底退出（上滑结束进程）再操作。"
            appendLog("拒绝写入：微博进程还在运行")
            return
        }

        busy = true
        let shouldLock = lockAfterWrite
        let result = await Task.detached { () -> WBWriteResult in
            if WBABStore.isLocked(prefs) { _ = WBSetPrefsLocked(prefs, false) }
            let r: WBWriteResult
            if !on && WBABStore.hasSnapshot(forKey: key.rawValue, inPreferences: prefs) {
                r = WBABStore.restoreKey(key.rawValue, inPreferences: prefs)
            } else {
                r = WBABStore.setKey(key.rawValue, on: on, inPreferences: prefs)
            }
            if r.ok && shouldLock {
                _ = WBSetPrefsLocked(prefs, true)
            }
            return r
        }.value

        busy = false
        appendSection("写入 \(key.title)", result.message)
        if !result.ok {
            lastError = result.message
        }
        await reloadStates(prefs: prefs, quiet: true)
    }

    func setLockAfterWrite(_ on: Bool) {
        lockAfterWrite = on
        defaults.set(on, forKey: kLockAfterWrite)
        if let prefs = prefsPath {
            _ = WBSetPrefsLocked(prefs, on)
            cacheLocked = on
        }
    }

    func unlockCache() async {
        guard let prefs = prefsPath else { return }
        let ok = await Task.detached { WBSetPrefsLocked(prefs, false) }.value
        if ok {
            cacheLocked = false
            appendLog("缓存已解锁，微博可以恢复从服务端同步 AB 配置。")
        }
    }

    // MARK: - 备份

    func refreshBackups() {
        let list = WBABStore.listBackups()
        backups = list.map { dict in
            BackupInfo(name: dict["name"] as? String ?? "?",
                       size: (dict["size"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    func backupNow() async {
        guard let prefs = prefsPath else {
            lastError = "未定位微博容器"
            return
        }
        busy = true
        let result = WBABStore.backupPreferences(prefs)
        appendLog(result.ok ? "已备份：\(result.message)" : "备份失败：\(result.message)")
        if result.ok {
            refreshBackups()
            lastError = nil
        } else {
            lastError = result.message
        }
        busy = false
    }

    func restoreBackup(_ name: String) async {
        guard let prefs = prefsPath else { return }
        if WBABStore.weiboRunning() {
            lastError = "微博正在运行，请先退出再还原。"
            return
        }
        busy = true
        let result = WBABStore.restoreBackupNamed(name, toPreferences: prefs)
        appendLog(result.message)
        if result.ok {
            await reloadStates(prefs: prefs, quiet: true)
        } else {
            lastError = result.message
        }
        busy = false
    }

    // MARK: - App Group

    var groupOverride: String { WBAppGroupOverride() ?? "" }

    func saveGroupOverride(_ text: String) {
        WBSetAppGroupOverride(text.trimmingCharacters(in: .whitespacesAndNewlines))
        appendLog("已更新 App Group 指定：\(text.isEmpty ? "自动" : text)")
        Task { await bootstrap() }
    }

    // MARK: - 诊断文本

    func diagnosticsText() -> String {
        var text = "【沙盒 / App Group】\n"
        text += WBAppGroupDiagnostics()
        text += "\n【AB 配置】\n"
        text += WBABStore.diagnostics(inPreferences: prefsPath ?? "")
        if !log.isEmpty {
            text += "\n【日志】\n" + log
        }
        var listingDiag: NSString?
        text += "\n【容器文件清单】\n" + WBContainerListing(containerPath, &listingDiag)
        text += "\n【启动日志】\n" + WBLaunchLog.recent()
        let boot = NSHomeDirectory() + "/Documents/WBDuoGlass-boot.log"
        text += "\n【dyld 启动标记】\n" + ((try? String(contentsOfFile: boot, encoding: .utf8)) ?? "(无：进程可能没到 main 就被杀了)")
        return text
    }
}