import Darwin
import Dispatch
import Foundation
import HalcyonPlatform
import Security

// Launched by launchd only: [path, "--client-requirement", <the app's designated requirement>].
let arguments = CommandLine.arguments
guard arguments.count == 3, arguments[1] == FanHelper.clientRequirementArgument, geteuid() == 0 else {
    exit(EX_USAGE)
}
var clientRequirement: SecRequirement?
guard SecRequirementCreateWithString(arguments[2] as CFString, [], &clientRequirement) == errSecSuccess,
    clientRequirement != nil
else { exit(EX_CONFIG) }

let daemon = HelperDaemon(clientRequirement: arguments[2])
daemon.start()
dispatchMain()
