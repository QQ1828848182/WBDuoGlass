import SwiftUI

@main
struct WBDuoGlassApp: App {
    @StateObject private var model = AppModel()

    init() {
        WBLaunchLog.append("启动 v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
        WBLaunchLog.installCrashHandler()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}
