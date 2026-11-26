import Foundation

/// Which distribution this binary was built for. Fixed at compile time: `Scripts/build-app.sh … appstore`
/// passes `-Xswiftc -DAPP_STORE`; every other build is the direct (website) edition.
enum AppEdition: Equatable, Sendable {
    /// Website download: Developer ID signed and notarized, background helper, fan control (Pro), Sparkle.
    case direct
    /// Mac App Store: sandboxed, monitoring only. No helper, SMC writes, licensing or Sparkle are built in.
    case appStore

    #if APP_STORE
    static let current: AppEdition = .appStore
    #else
    static let current: AppEdition = .direct
    #endif

    /// Fan control needs the privileged helper, which the App Store sandbox cannot install.
    var allowsFanControl: Bool { self == .direct }

    /// Where the full (website) edition is downloaded.
    static let websiteURL = URL(string: "https://github.com/Serein-Zhang/SereinFan/releases/latest")!

    /// `CFBundleIdentifier` of this edition's app bundle, as written by `Scripts/build-app.sh`.
    var bundleIdentifier: String {
        switch self {
        case .direct: "com.serein.fanfold"
        case .appStore: "com.serein.fanfold.appstore"
        }
    }
}
