import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

@Suite
struct PerformanceLayoutTests {
    @Test func initializationAndDecodingNormalizeOrder() throws {
        let layout = PerformanceLayoutConfiguration(order: [.network, .gpu, .network])
        #expect(layout.order == [.network, .gpu, .cpu, .memory, .disk])

        let decoded = try #require(PerformanceLayoutConfiguration.decode(
            #"{"order":["network","unknown","gpu","network"]}"#))
        #expect(decoded.order == [.network, .gpu, .cpu, .memory, .disk])
    }

    @Test func encodeDecodeRoundTripPreservesNormalizedOrder() throws {
        let layout = PerformanceLayoutConfiguration(order: [.disk, .cpu, .disk, .network])
        #expect(layout.order == [.disk, .cpu, .network, .memory, .gpu])

        let decoded = try #require(PerformanceLayoutConfiguration.decode(layout.encode()))
        #expect(decoded == layout)
        #expect(PerformanceLayoutConfiguration.decode("") == nil)
        #expect(PerformanceLayoutConfiguration.decode("not-json") == nil)
        #expect(PerformanceLayoutConfiguration.decode(#"{"order":["cpu"]}"#) != nil)
    }

    @Test func moveByHonorsNeighborAndBoundaryPositions() {
        var layout = PerformanceLayoutConfiguration.standard
        #expect(!layout.canMove(.cpu, by: -1))
        #expect(!layout.canMove(.network, by: 1))
        #expect(!layout.canMove(.gpu, by: 0))
        #expect(layout.canMove(.gpu, by: -1))
        #expect(layout.canMove(.gpu, by: 1))

        layout.move(.cpu, by: -1)
        layout.move(.network, by: 1)
        #expect(layout == .standard)

        layout.move(.gpu, by: -1)
        #expect(layout.order == [.cpu, .gpu, .memory, .disk, .network])
        layout.move(.gpu, by: 1)
        #expect(layout == .standard)
    }

    @Test func moveBeforeSupportsEarlierLaterEndAndSelfTargets() {
        var layout = PerformanceLayoutConfiguration.standard
        layout.move(.network, before: .memory)
        #expect(layout.order == [.cpu, .network, .memory, .gpu, .disk])

        layout.move(.network, before: .disk)
        #expect(layout.order == [.cpu, .memory, .gpu, .network, .disk])

        layout.move(.gpu, before: nil)
        #expect(layout.order == [.cpu, .memory, .network, .disk, .gpu])

        let beforeSelfMove = layout
        layout.move(.disk, before: .disk)
        #expect(layout == beforeSelfMove)
    }

    @Test func moveToStartAndEndUpdatesOrderAndPreservesNoOpBoundaries() {
        var layout = PerformanceLayoutConfiguration.standard
        layout.moveToStart(.gpu)
        #expect(layout.order == [.gpu, .cpu, .memory, .disk, .network])
        layout.moveToStart(.gpu)
        #expect(layout.order == [.gpu, .cpu, .memory, .disk, .network])

        layout.moveToEnd(.cpu)
        #expect(layout.order == [.gpu, .memory, .disk, .network, .cpu])
        layout.moveToEnd(.cpu)
        #expect(layout.order == [.gpu, .memory, .disk, .network, .cpu])
    }

    @Test func standardStateTracksTheDefaultOrder() {
        #expect(PerformanceLayoutConfiguration.standard.isStandard)
        #expect(PerformanceLayoutConfiguration(order: [.network]).isStandard == false)
        #expect(PerformanceLayoutConfiguration(order: PerformanceModuleKind.defaults).isStandard)
    }

    @Test func networkSelectionStorageValuesRoundTripAndUnknownValuesFallBack() {
        for selection in [
            NetworkInterfaceSelection.automatic,
            .allPhysical,
            .interface("en0"),
        ] {
            #expect(NetworkInterfaceSelection(storageValue: selection.storageValue) == selection)
        }

        #expect(NetworkInterfaceSelection(storageValue: nil) == .automatic)
        #expect(NetworkInterfaceSelection(storageValue: "") == .automatic)
        #expect(NetworkInterfaceSelection(storageValue: "unknown") == .automatic)
        #expect(NetworkInterfaceSelection(storageValue: "if:") == .automatic)
    }

    @Test func storedSelectionReadsFromAnIsolatedDefaultsSuite() throws {
        let suiteName = "PerformanceLayoutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(NetworkInterfaceSelection.stored(in: defaults) == .automatic)
        defaults.set("if:en9", forKey: NetworkInterfaceSelection.defaultsKey)
        #expect(NetworkInterfaceSelection.stored(in: defaults) == .interface("en9"))
    }
}
