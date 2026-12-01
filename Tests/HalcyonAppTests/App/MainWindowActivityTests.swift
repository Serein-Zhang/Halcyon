import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite @MainActor
struct MainWindowActivityTests {
    enum Interruption: CaseIterable, Sendable {
        case appHidden, orderedOut, miniaturized, occluded
    }

    @Test(arguments: Interruption.allCases)
    func anOpenWindowStopsRequestingRawSensorsUntilItReturns(_ interruption: Interruption) {
        let model = AppModel(settings: AppSettings())
        model.selection = .sensors
        model.mainWindowIsOpen = true
        model.updateMainWindowActivity(
            appHidden: false, orderedIn: true, miniaturized: false, occluded: false)
        #expect(model.mainWindowVisible)
        #expect(model.wantsRawSensors)

        model.updateMainWindowActivity(
            appHidden: interruption == .appHidden,
            orderedIn: interruption != .orderedOut,
            miniaturized: interruption == .miniaturized,
            occluded: interruption == .occluded)
        #expect(model.mainWindowIsOpen)
        #expect(!model.mainWindowVisible)
        #expect(!model.wantsRawSensors)

        model.updateMainWindowActivity(
            appHidden: false, orderedIn: true, miniaturized: false, occluded: false)
        #expect(model.mainWindowVisible)
        #expect(model.wantsRawSensors)
    }

    @Test func closingStopsRawSensorsEvenIfAVisibleNotificationArrivesBeforeReopening() {
        let model = AppModel(settings: AppSettings())
        model.selection = .sensors
        model.mainWindowIsOpen = true
        model.updateMainWindowActivity(
            appHidden: false, orderedIn: true, miniaturized: false, occluded: false)
        #expect(model.wantsRawSensors)

        model.mainWindowIsOpen = false
        #expect(!model.mainWindowVisible)
        #expect(!model.wantsRawSensors)

        model.updateMainWindowActivity(
            appHidden: false, orderedIn: true, miniaturized: false, occluded: false)
        #expect(!model.mainWindowIsOpen)
        #expect(!model.mainWindowVisible)
        #expect(!model.wantsRawSensors)

        model.mainWindowIsOpen = true
        model.updateMainWindowActivity(
            appHidden: false, orderedIn: true, miniaturized: false, occluded: false)
        #expect(model.mainWindowVisible)
        #expect(model.wantsRawSensors)
    }
}
