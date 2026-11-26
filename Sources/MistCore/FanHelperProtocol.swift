// The helper exists in the direct (website) edition only; App Store builds (`-DAPP_STORE`) compile
// none of the wire protocol.
#if !APP_STORE
import Foundation

/// Fixed identities shared by the app, the one-shot installer and the resident helper.
package enum FanHelper {
    package static let label = "com.serein.fanfold.helper"
    /// 2: any Apple silicon Mac with one to four fans, mode keys `F#md` or `F#Md`.
    package static let protocolVersion = 2
    package static let installedHelperPath = "/Library/PrivilegedHelperTools/com.serein.fanfold.helper"
    package static let launchDaemonPlistPath = "/Library/LaunchDaemons/com.serein.fanfold.helper.plist"
    package static let bundledHelperRelativePath = "Contents/Library/LaunchServices/com.serein.fanfold.helper"
    package static let clientRequirementArgument = "--client-requirement"
    package static let appBundleIdentifier = "com.serein.fanfold"
}

/// One JSON-encoded `HelperRequest` in, one JSON-encoded `HelperReply` out.
@objc package protocol FanHelperXPC {
    func perform(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
}

package enum HelperRequest: Codable, Sendable, Equatable {
    case status
    case automatic
    case fixed([Int: Int])
}

package enum HelperControlState: Codable, Sendable, Equatable {
    case automatic
    case applying([Int: Int])
    case holding([Int: Int])
    /// A safety guard handed the fans back to the system; stays automatic until the next `fixed`.
    case fallback(String)
    /// The hand-back could not be confirmed; new `fixed` requests are refused until the Mac restarts.
    case failed(String)
    /// The architecture or fan inventory is not supported; SMC is never written.
    case unsupported(String)
}

package struct HelperReply: Codable, Sendable, Equatable {
    package let protocolVersion: Int
    package let state: HelperControlState
    package let error: String?

    package init(protocolVersion: Int = FanHelper.protocolVersion, state: HelperControlState, error: String? = nil) {
        self.protocolVersion = protocolVersion
        self.state = state
        self.error = error
    }
}
#endif
