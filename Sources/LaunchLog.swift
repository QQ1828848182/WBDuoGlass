//
//  LaunchLog.swift
//  WBDuoGlass
//
//  启动面包屑 + 未捕获异常记录。闪退时可在 App 的「诊断」页或
//  「文件」App → 我的 iPhone → 微博玻璃开关 → WBDuoGlass-launch.log 查看。
//

import Foundation

enum WBLaunchLog {
    private static let queue = DispatchQueue(label: "wbduoglass.launchlog")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    static var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return docs.appendingPathComponent("WBDuoGlass-launch.log")
    }

    static func append(_ line: String) {
        queue.sync {
            let text = "[\(formatter.string(from: Date()))] \(line)\n"
            let url = fileURL
            var content = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            content += text
            // 只保留最近约 400 行，避免无限增长。
            if content.count > 60_000 {
                let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
                content = lines.suffix(400).joined(separator: "\n")
            }
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func recent() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "(无)"
    }

    static func installCrashHandler() {
        NSSetUncaughtExceptionHandler(wbUncaughtExceptionHandler)
    }
}

/// 必须是全局函数：NSSetUncaughtExceptionHandler 需要不带捕获的 C 函数指针。
private func wbUncaughtExceptionHandler(_ exception: NSException) {
    WBLaunchLog.append("EXCEPTION \(exception.name.rawValue): \(exception.reason ?? "")")
    WBLaunchLog.append(exception.callStackSymbols.joined(separator: "\n"))
}
