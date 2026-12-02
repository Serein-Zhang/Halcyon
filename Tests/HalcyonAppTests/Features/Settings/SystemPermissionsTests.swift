import Darwin
import Foundation
import Testing

@testable import HalcyonApp

struct SystemPermissionsTests {
    /// Only a refused open (`EPERM`) means Full Disk Access is missing; a missing probe file, an
    /// ordinary POSIX denial or an I/O error says nothing about it.
    @Test
    func fullDiskAccessProbeOnlyReportsNotGrantedForTCCRefusal() {
        #expect(SystemPermissionStatus.fullDiskAccess(openError: 0) == .granted)
        #expect(SystemPermissionStatus.fullDiskAccess(openError: EPERM) == .notGranted)
        for error in [ENOENT, EACCES, EIO, ENOTDIR, EINTR] {
            #expect(SystemPermissionStatus.fullDiskAccess(openError: error) == .unknown)
        }
    }

    @Test
    func fullDiskAccessProbeSkipsMissingPaths() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }

        let file = directory.appendingPathComponent("probe")
        try Data().write(to: file)
        let missingPaths = [
            directory.appendingPathComponent("missing").path,
            file.appendingPathComponent("not-a-directory").path,
        ]

        let found = SystemPermissionReader.probeFullDiskAccess(paths: missingPaths + [file.path])
        let missing = SystemPermissionReader.probeFullDiskAccess(paths: missingPaths)
        #expect(SystemPermissionStatus.fullDiskAccess(openError: found) == .granted)
        #expect(SystemPermissionStatus.fullDiskAccess(openError: missing) == .unknown)
    }

    @Test @MainActor
    func statesStayUnknownUntilReadAndKeepUnknownApartFromNotGranted() {
        let states = SystemPermissionStates()
        for permission in SystemPermission.allCases {
            #expect(states.status(of: permission) == .unknown)
        }
        states.refresh(using: .snapshotFixture)
        #expect(states.status(of: .fullDiskAccess) == .unknown)
        #expect(states.status(of: .accessibility) == .granted)
        #expect(states.status(of: .inputMonitoring) == .notGranted)
        #expect(SystemPermissionStatus.unknown.title != SystemPermissionStatus.notGranted.title)
    }
}

extension SystemPermissionReader {
    /// One permission in each state, so snapshots and tests never read the real system.
    static let snapshotFixture = SystemPermissionReader { permission in
        switch permission {
        case .fullDiskAccess: .unknown
        case .accessibility: .granted
        case .inputMonitoring: .notGranted
        }
    }
}
