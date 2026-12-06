import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite @MainActor struct SweepDeletionSheetContractTests {
    @Test func promptUsesLiveConfirmationCountAndAllocatedSizeAsItsDisplaySource() {
        let url = URL(fileURLWithPath: "/sweep-deletion-contract/partial-cache", isDirectory: true)
        let selection = SweepSelection(
            scanID: UUID(), paths: [url], usage: SweepUsage(allocated: 1_024, logical: 2_048))
        let item = SweepViewModel.SelectedItem(
            id: url, name: "Partial cache", usage: nil, isComplete: false,
            safety: .safe, category: .cache, owner: nil, isTrashOnly: false)
        let prompt = SweepViewModel.DirectDeletionPrompt(
            selection: selection,
            confirmation: SweepConfirmation(
                id: UUID(), itemCount: 7, usage: SweepUsage(allocated: 8_192, logical: 16_384)),
            items: [item])

        // The sheet's destructive-button count and allocated-size text both come from these values.
        #expect(prompt.count == 7)
        #expect(prompt.allocatedBytes == 8_192)
        #expect(prompt.isSizeKnown)
        #expect(prompt.isSizeLowerBound)
    }

    @Test func unknownSizeIsMarkedUnknownAndCancellingNeverCleans() async throws {
        let rootURL = URL(fileURLWithPath: "/sweep-deletion-contract", isDirectory: true)
        let unknownFolder = SweepNode(
            id: .item(rootURL.appendingPathComponent("unknown-folder", isDirectory: true)),
            name: "Unknown folder", kind: .folder, usage: nil, isComplete: true, safety: .safe)
        let root = SweepNode(
            id: .item(rootURL), name: "Fixture", kind: .folder, usage: nil, isComplete: false,
            children: [unknownFolder], safety: .protectedReadOnly)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value

        model.setSelected(true, node: unknownFolder)
        #expect(model.canDeleteDirectly)
        await model.requestDirectDeletion(using: service)
        let prompt = try #require(model.pendingDirectDeletion)

        #expect(prompt.count == 1)
        #expect(prompt.allocatedBytes == 0)
        // SweepDeletionSheet displays 「—」 when this source flag is false, not a formatted zero.
        #expect(!prompt.isSizeKnown)
        #expect(prompt.isSizeLowerBound)

        model.dismissDirectDeletion()
        #expect(model.pendingDirectDeletion == nil)
        #expect(service.cleanCalls.isEmpty)
    }
}
