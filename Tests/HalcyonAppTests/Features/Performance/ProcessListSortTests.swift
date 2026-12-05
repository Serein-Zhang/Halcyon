import HalcyonPlatform
import Testing

@testable import HalcyonApp

@Suite
struct ProcessListSortTests {
    @Test
    func cpuSortKeepsValuesAboveOneHundredAndZeroDistinctFromUnknown() {
        let rows = [
            row(pid: 41, name: "Busy", cpu: 240.5),
            row(pid: 42, name: "Idle", cpu: 0),
            row(pid: 43, name: "Working", cpu: 12.5),
            row(pid: 44, name: "Unknown", cpu: nil, availability: .unavailable),
        ]
        var sorting = ProcessListSort.initial
        sorting.column = .cpu

        sorting.ascending = true
        #expect(sorting.rows(rows, matching: "").map(\.id) == [42, 43, 41, 44])

        sorting.ascending = false
        #expect(sorting.rows(rows, matching: "").map(\.id) == [41, 43, 42, 44])
    }

    @Test
    func memorySortOrdersByteCountsNumericallyAndKeepsUnknownLast() {
        let rows = [
            row(pid: 10, name: "Large", memory: 1_073_741_824),
            row(pid: 11, name: "Small", memory: 512_000),
            row(pid: 12, name: "Unknown", memory: nil, availability: .unavailable),
            row(pid: 13, name: "Medium", memory: 10_485_760),
        ]
        var sorting = ProcessListSort.initial
        sorting.column = .memory

        sorting.ascending = true
        #expect(sorting.rows(rows, matching: "").map(\.id) == [11, 13, 10, 12])

        sorting.ascending = false
        #expect(sorting.rows(rows, matching: "").map(\.id) == [10, 13, 11, 12])
    }

    @Test
    func nameSortUsesNaturalOrderAndPIDForEqualNames() {
        let rows = [
            row(pid: 20, name: "Renderer 2"),
            row(pid: 12, name: "Renderer 12"),
            row(pid: 11, name: "Renderer 2"),
        ]
        var sorting = ProcessListSort.initial
        sorting.column = .name
        sorting.ascending = true
        #expect(sorting.rows(rows, matching: "").map(\.id) == [11, 20, 12])

        sorting.ascending = false
        #expect(sorting.rows(rows, matching: "").map(\.id) == [12, 11, 20])
    }

    @Test
    func queryMatchesNamesWithoutCaseOrDiacriticAndMatchesPID() {
        let rows = [
            row(pid: 8, name: "Café Renderer"),
            row(pid: 47, name: "cafe Helper"),
            row(pid: 347, name: "Other Process"),
        ]
        var sorting = ProcessListSort.initial
        sorting.column = .name

        #expect(Set(sorting.rows(rows, matching: "CAFE").map(\.id)) == Set([8, 47]))
        #expect(sorting.rows(rows, matching: "347").map(\.id) == [347])
    }

    @Test
    func blankQueryIncludesEveryRow() {
        let rows = [
            row(pid: 20, name: "Renderer 2"),
            row(pid: 12, name: "Renderer 12"),
            row(pid: 11, name: "Renderer 2"),
        ]
        let sorting = ProcessListSort.initial
        let all = sorting.rows(rows, matching: "").map(\.id)
        let whitespace = sorting.rows(rows, matching: " \n\t ").map(\.id)

        #expect(all.count == rows.count)
        #expect(Set(whitespace) == Set(all))
    }

    @Test
    func selectingSortColumnAppliesColumnDefaultsAndTogglesDirection() {
        var sorting = ProcessListSort.initial
        let initialColumn = sorting.column
        let initialDirection = sorting.ascending

        sorting.select(initialColumn)
        #expect(sorting.ascending != initialDirection)
        sorting.select(initialColumn)
        #expect(sorting.ascending == initialDirection)

        for (column, defaultDirection) in [
            (ProcessSortColumn.name, true),
            (.cpu, false),
            (.memory, false),
        ] {
            if sorting.column == column {
                let bridge: ProcessSortColumn = column == .name ? .cpu : .name
                sorting.select(bridge)
            }
            sorting.select(column)
            #expect(sorting.column == column)
            #expect(sorting.ascending == defaultDirection)
        }
    }

    private func row(
        pid: Int32,
        name: String,
        cpu: Double? = nil,
        memory: UInt64? = nil,
        availability: ProcessReadingAvailability = .readable
    ) -> ProcessListRow {
        let sample = ProcessSample(
            pid: pid,
            identity: nil,
            name: name,
            ownerUID: nil,
            cpuPercent: cpu,
            memoryBytes: memory,
            availability: availability)
        return ProcessListRow(sample: sample, name: name, kind: .application)
    }
}
