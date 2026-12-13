import Foundation
import ServiceManagement

final class LaunchAtLoginManager {
    static let shared = LaunchAtLoginManager()

    private let label = "com.levi.antiburn"
    private let legacyLabel = "com.antiburn.mac"

    private var plistURL: URL {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    private var legacyPlistURL: URL {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return home.appendingPathComponent("Library/LaunchAgents/\(legacyLabel).plist")
    }

    private init() {}

    func setEnabled(_ enabled: Bool) {
        // Always unregister SMAppService and remove any legacy duplicate plist so only ONE mechanism launches AntiBurn at login!
        try? SMAppService.mainApp.unregister()
        try? FileManager.default.removeItem(at: legacyPlistURL)

        if enabled {
            installLaunchAgent()
        } else {
            removeLaunchAgent()
        }
    }

    private func installLaunchAgent() {
        guard let execPath = Bundle.main.executablePath else { return }
        let dir = plistURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let plistDict: [String: Any] = [
            "Label": label,
            "ProgramArguments": [execPath],
            "WorkingDirectory": FileManager.default.currentDirectoryPath,
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]

        if let data = try? PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0) {
            try? data.write(to: plistURL, options: .atomic)
        }
    }

    private func removeLaunchAgent() {
        try? FileManager.default.removeItem(at: plistURL)
        try? FileManager.default.removeItem(at: legacyPlistURL)
    }
}
