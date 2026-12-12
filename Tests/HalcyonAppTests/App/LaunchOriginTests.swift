import AppKit
import HalcyonCore
import Testing

@testable import HalcyonApp

@Suite
struct LaunchOriginTests {
    @Test func missingEventIsManual() {
        #expect(LaunchOrigin(launchEvent: nil, backgroundArgument: false) == .manual)
    }

    @Test func openApplicationWithoutLaunchPropertyIsManual() {
        let event = launchEvent()
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: false) == .manual)
    }

    @Test func openApplicationMarkedAsLoginItemIsLoginItem() {
        let event = launchEvent(launchedAs: OSType(keyAELaunchedAsLogInItem))
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: false) == .loginItem)
    }

    @Test func openApplicationMarkedAsServiceItemIsManual() {
        let event = launchEvent(launchedAs: OSType(keyAELaunchedAsServiceItem))
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: false) == .manual)
    }

    @Test func reopenApplicationMarkedAsLoginItemIsManual() {
        let event = launchEvent(
            eventID: AEEventID(kAEReopenApplication),
            launchedAs: OSType(keyAELaunchedAsLogInItem))
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: false) == .manual)
    }

    @Test func openDocumentsMarkedAsLoginItemIsManual() {
        let event = launchEvent(
            eventID: AEEventID(kAEOpenDocuments),
            launchedAs: OSType(keyAELaunchedAsLogInItem))
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: false) == .manual)
    }

    @Test func nonCoreEventMarkedAsLoginItemIsManual() {
        let event = launchEvent(
            eventClass: AEEventClass(0x12345678),
            launchedAs: OSType(keyAELaunchedAsLogInItem))
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: false) == .manual)
    }

    @Test func backgroundArgumentTakesPrecedenceOverLoginItemEvent() {
        let event = launchEvent(launchedAs: OSType(keyAELaunchedAsLogInItem))
        #expect(LaunchOrigin(launchEvent: event, backgroundArgument: true) == .backgroundArgument)
    }
}

private func launchEvent(
    eventClass: AEEventClass = AEEventClass(kCoreEventClass),
    eventID: AEEventID = AEEventID(kAEOpenApplication),
    launchedAs: OSType? = nil
) -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor(
        eventClass: eventClass,
        eventID: eventID,
        targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID))
    if let launchedAs {
        event.setParam(
            NSAppleEventDescriptor(enumCode: launchedAs),
            forKeyword: AEKeyword(keyAEPropData))
    }
    return event
}
