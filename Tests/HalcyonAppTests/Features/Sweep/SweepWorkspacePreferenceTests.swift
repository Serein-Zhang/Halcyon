import Testing
@testable import HalcyonApp

@Suite
struct SweepWorkspacePreferenceTests {
    @Test
    func savedWorkspaceRawValuesRemainCompatible() {
        #expect(SweepWorkspace(rawValue: "junk") == .junk)
        #expect(SweepWorkspace(rawValue: "browse") == .browse)
        #expect(SweepWorkspace(rawValue: "duplicates") == .duplicates)
        #expect(SweepWorkspace(rawValue: "boost") == .boost)
    }
}
