import Foundation

/// Per-app limits on what VoiceFlow reads, keeps and sends.
public struct AppPrivacyRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var bundleID: String
    public var appName: String
    /// Don't read the text around the cursor, the window title or the conversation on screen.
    public var noScreenContext: Bool
    /// Don't save dictations from this app to History.
    public var noHistory: Bool
    /// Never send text from this app to Claude: use local AI or basic offline cleanup.
    public var noCloudAI: Bool
    /// Don't watch for fixes after inserting.
    public var noLearning: Bool

    public init(
        id: UUID = UUID(), bundleID: String, appName: String, noScreenContext: Bool = true,
        noHistory: Bool = true, noCloudAI: Bool = true, noLearning: Bool = true
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.noScreenContext = noScreenContext
        self.noHistory = noHistory
        self.noCloudAI = noCloudAI
        self.noLearning = noLearning
    }

    /// Password managers and keychains: nothing read, kept or sent.
    public static let defaults: [AppPrivacyRule] = [
        ("com.1password.1password", "1Password"),
        ("com.agilebits.onepassword7", "1Password 7"),
        ("com.bitwarden.desktop", "Bitwarden"),
        ("com.apple.keychainaccess", "Keychain Access"),
        ("com.apple.Passwords", "Passwords"),
        ("com.lastpass.lastpassmacdesktop", "LastPass"),
        ("com.dashlane.dashlanephonefinal", "Dashlane"),
    ].map { AppPrivacyRule(bundleID: $0.0, appName: $0.1) }
}

/// What VoiceFlow may do in the app being dictated into, after privacy rules.
public struct AppPermissions: Equatable, Sendable {
    public var screenContext: Bool
    public var history: Bool
    public var cloudAI: Bool
    public var learning: Bool

    public static let all = AppPermissions(screenContext: true, history: true, cloudAI: true, learning: true)
}

public extension VoiceFlowConfig {
    func privacyRule(for bundleID: String?) -> AppPrivacyRule? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return privacyRules.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    func permissions(for bundleID: String?) -> AppPermissions {
        let rule = privacyRule(for: bundleID)
        return AppPermissions(
            screenContext: useScreenContext && !(rule?.noScreenContext ?? false),
            history: keepHistory && !(rule?.noHistory ?? false),
            cloudAI: !(rule?.noCloudAI ?? false),
            learning: learnFromEdits && !(rule?.noLearning ?? false))
    }
}
