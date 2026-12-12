import AppKit
import HalcyonCore

extension LaunchOrigin {
    /// Capture `currentAppleEvent` at the very beginning of `applicationDidFinishLaunching`;
    /// afterward it no longer refers to the launch event.
    init(launchEvent event: NSAppleEventDescriptor?, backgroundArgument: Bool) {
        if backgroundArgument {
            self = .backgroundArgument
            return
        }

        if let event,
            event.eventClass == AEEventClass(kCoreEventClass),
            event.eventID == AEEventID(kAEOpenApplication),
            event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                == OSType(keyAELaunchedAsLogInItem)
        {
            self = .loginItem
        } else {
            self = .manual
        }
    }
}
