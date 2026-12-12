import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepSimulatorDevicesTests {
    private let runtime = "com.apple.CoreSimulator.SimRuntime.iOS-16-4"

    @Test func reportsUnavailableDeviceWithInferredRuntimeVersion() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }
        let device = fixture.url("Devices", "device-1")
        try writeSimulatorDevice(["runtime": runtime, "name": "iPhone 14"], at: device)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: [])
        #expect(devices.unavailableDeviceDescription(at: device) == "iPhone 14 · iOS 16.4")
    }

    @Test func returnsNilWhenDeviceRuntimeIsInstalled() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }
        let device = fixture.url("Devices", "device-1")
        try writeSimulatorDevice(["runtime": runtime, "name": "iPhone 14"], at: device)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: [runtime])
        #expect(devices.unavailableDeviceDescription(at: device) == nil)
    }

    @Test func returnsNilWhenInstalledRuntimeSetIsUnknown() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }
        let device = fixture.url("Devices", "device-1")
        try writeSimulatorDevice(["runtime": runtime, "name": "iPhone 14"], at: device)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: nil)
        #expect(devices.unavailableDeviceDescription(at: device) == nil)
    }

    @Test func returnsNilForDamagedOrIncompleteDevicePlists() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }

        let damagedDevice = fixture.url("Devices", "damaged")
        try FileManager.default.createDirectory(at: damagedDevice, withIntermediateDirectories: true)
        try Data("not a property list".utf8)
            .write(to: damagedDevice.appendingPathComponent("device.plist"))

        let missingRuntime = fixture.url("Devices", "missing-runtime")
        try writeSimulatorDevice(["name": "iPhone 14"], at: missingRuntime)

        let missingName = fixture.url("Devices", "missing-name")
        try writeSimulatorDevice(["runtime": runtime], at: missingName)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: [])
        #expect(devices.unavailableDeviceDescription(at: damagedDevice) == nil)
        #expect(devices.unavailableDeviceDescription(at: missingRuntime) == nil)
        #expect(devices.unavailableDeviceDescription(at: missingName) == nil)
    }
    @Test func returnsNilWhenDevicePlistIsSymbolicLink() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }

        let target = fixture.url("outside", "valid-device")
        try writeSimulatorDevice(["runtime": runtime, "name": "iPhone 14"], at: target)

        let linkedPlistDevice = fixture.url("Devices", "linked-plist")
        try FileManager.default.createDirectory(at: linkedPlistDevice, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: linkedPlistDevice.appendingPathComponent("device.plist"),
            withDestinationURL: target.appendingPathComponent("device.plist"))

        let linkedDirectory = fixture.url("Devices", "linked-directory")
        try FileManager.default.createSymbolicLink(
            at: linkedDirectory, withDestinationURL: target)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: [])
        #expect(devices.unavailableDeviceDescription(at: linkedPlistDevice) == nil)
        #expect(devices.unavailableDeviceDescription(at: linkedDirectory) == nil)
    }

    @Test func preservesRuntimeIdentifierWhenVersionCannotBeInferred() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }
        let unknownRuntime = "com.apple.CoreSimulator.SimRuntime.iOS-preview"
        let device = fixture.url("Devices", "device-1")
        try writeSimulatorDevice(["runtime": unknownRuntime, "name": "Test Device"], at: device)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: [])
        #expect(devices.unavailableDeviceDescription(at: device)
                == "Test Device · com.apple.CoreSimulator.SimRuntime.iOS-preview")
    }

    @Test func returnsNilWhenDevicePlistExceedsOneMiB() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }

        let device = fixture.url("Devices", "oversized")
        try writeSimulatorDevice(
            ["runtime": runtime, "name": "iPhone 14", "extra": String(repeating: "x", count: 1_048_600)],
            at: device)

        let devices = SweepSimulatorDevices(installedRuntimeIdentifiers: [])
        #expect(devices.unavailableDeviceDescription(at: device) == nil)
    }

    @Test func discoversRuntimeBundlesFromAllSupportedRoots() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }

        let profileRuntime = "com.apple.CoreSimulator.SimRuntime.iOS-17-0"
        let volumeRuntime = "com.apple.CoreSimulator.SimRuntime.watchOS-10-0"
        let xcodeRuntime = "com.apple.CoreSimulator.SimRuntime.tvOS-17-0"
        let nestedXcodeRuntime = "com.apple.CoreSimulator.SimRuntime.watchOS-11-0"
        let homeXcodeRuntime = "com.apple.CoreSimulator.SimRuntime.iOS-18-0"
        let selectedXcodeRuntime = "com.apple.CoreSimulator.SimRuntime.tvOS-18-0"
        let imageRuntime = "com.apple.CoreSimulator.SimRuntime.visionOS-1-0"

        try writeRuntimeBundle(
            profileRuntime,
            at: fixture.url("Library", "Developer", "CoreSimulator", "Profiles", "Runtimes", "iOS.simruntime"))
        try writeRuntimeBundle(
            volumeRuntime,
            at: fixture.url("Library", "Developer", "CoreSimulator", "Volumes", "watchOS-volume",
                            "Library", "Developer", "CoreSimulator", "Profiles", "Runtimes", "watchOS.simruntime"))
        try writeRuntimeBundle(
            xcodeRuntime,
            at: fixture.url("Applications", "Xcode-beta.app", "Contents", "Developer", "Platforms",
                            "AppleTVSimulator.platform", "Library", "Developer", "CoreSimulator", "Profiles",
                            "Runtimes", "tvOS.simruntime"))
        try writeRuntimeBundle(
            nestedXcodeRuntime,
            at: fixture.url("Applications", "Vendor", "Xcode-nested.app", "Contents", "Developer", "Platforms",
                            "WatchSimulator.platform", "Library", "Developer", "CoreSimulator", "Profiles",
                            "Runtimes", "watchOS.simruntime"))

        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let homeRoot = homePath.split(separator: "/").reduce(fixture.root) { directory, component in
            directory.appendingPathComponent(String(component), isDirectory: true)
        }
        try writeRuntimeBundle(
            homeXcodeRuntime,
            at: homeRoot.appendingPathComponent("Applications", isDirectory: true)
                .appendingPathComponent("Xcode-user.app", isDirectory: true)
                .appendingPathComponent("Contents", isDirectory: true)
                .appendingPathComponent("Developer", isDirectory: true)
                .appendingPathComponent("Platforms", isDirectory: true)
                .appendingPathComponent("iPhoneSimulator.platform", isDirectory: true)
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Developer", isDirectory: true)
                .appendingPathComponent("CoreSimulator", isDirectory: true)
                .appendingPathComponent("Profiles", isDirectory: true)
                .appendingPathComponent("Runtimes", isDirectory: true)
                .appendingPathComponent("iOS.simruntime", isDirectory: true))

        let selectedDeveloper = fixture.url("SelectedXcode", "Contents", "Developer")
        try writeRuntimeBundle(
            selectedXcodeRuntime,
            at: selectedDeveloper.appendingPathComponent("Platforms", isDirectory: true)
                .appendingPathComponent("TVSimulator.platform", isDirectory: true)
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Developer", isDirectory: true)
                .appendingPathComponent("CoreSimulator", isDirectory: true)
                .appendingPathComponent("Profiles", isDirectory: true)
                .appendingPathComponent("Runtimes", isDirectory: true)
                .appendingPathComponent("tvOS.simruntime", isDirectory: true))
        let xcodeSelectLink = fixture.url("var", "db", "xcode_select_link")
        try FileManager.default.createDirectory(
            at: xcodeSelectLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: xcodeSelectLink,
            withDestinationURL: URL(fileURLWithPath: "/SelectedXcode/Contents/Developer", isDirectory: true))

        let imagesDirectory = fixture.url("Library", "Developer", "CoreSimulator", "Images")
        try writePropertyList(
            ["images": [["identifier": imageRuntime]], "standaloneBundles": []],
            to: imagesDirectory.appendingPathComponent("images.plist"))

        let discovered = SweepSimulatorDevices.discoverInstalledRuntimeIdentifiers(at: fixture.root)
        #expect(discovered == Set([
            profileRuntime, volumeRuntime, xcodeRuntime, nestedXcodeRuntime, homeXcodeRuntime,
            selectedXcodeRuntime, imageRuntime,
        ]))
    }

    @Test func returnsUnknownWhenImagesRegistryCannotBeReadOrParsed() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }
        let knownRuntime = "com.apple.CoreSimulator.SimRuntime.iOS-17-0"
        try writeRuntimeBundle(
            knownRuntime,
            at: fixture.url("Library", "Developer", "CoreSimulator", "Profiles", "Runtimes", "iOS.simruntime"))

        let imagesDirectory = fixture.url("Library", "Developer", "CoreSimulator", "Images")
        try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        let missingRegistry = SweepSimulatorDevices.discoverInstalledRuntimeIdentifiers(at: fixture.root)
        #expect(missingRegistry == nil)

        try Data("damaged plist".utf8).write(to: imagesDirectory.appendingPathComponent("images.plist"))
        let damagedRegistry = SweepSimulatorDevices.discoverInstalledRuntimeIdentifiers(at: fixture.root)
        #expect(damagedRegistry == nil)
    }

    @Test func skipsSelectedDeveloperDirectoryAlreadyScannedFromXcodeBundle() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }

        let runtime = "com.apple.CoreSimulator.SimRuntime.iOS-17-0"
        try writeRuntimeBundle(
            runtime,
            at: fixture.url(
                "Applications", "Xcode-beta.app", "Contents", "Developer", "Platforms",
                "iPhoneSimulator.platform", "Library", "Developer", "CoreSimulator", "Profiles",
                "Runtimes", "iOS.simruntime"))
        let xcodeSelectLink = fixture.url("var", "db", "xcode_select_link")
        try FileManager.default.createDirectory(
            at: xcodeSelectLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: xcodeSelectLink,
            withDestinationURL: URL(
                fileURLWithPath: "/Applications/Xcode-beta.app/Contents/Developer",
                isDirectory: true))

        #expect(SweepSimulatorDevices.discoverInstalledRuntimeIdentifiers(at: fixture.root) == Set([runtime]))
    }

    @Test func returnsUnknownWhenNoRuntimeIdentifiersAreDiscovered() throws {
        let fixture = try SweepSimulatorDevicesTestDirectory()
        defer { fixture.remove() }

        #expect(SweepSimulatorDevices.discoverInstalledRuntimeIdentifiers(at: fixture.root) == nil)
    }
}

private struct SweepSimulatorDevicesTestDirectory {
    let root: URL

    init() throws {
        let proposed = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-simulator-devices-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: proposed, withIntermediateDirectories: false)
        root = proposed
    }

    func url(_ components: String...) -> URL {
        components.reduce(root) { directory, component in
            directory.appendingPathComponent(component, isDirectory: true)
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private func writeSimulatorDevice(_ device: [String: String], at directory: URL) throws {
    try writePropertyList(device, to: directory.appendingPathComponent("device.plist"))
}

private func writeRuntimeBundle(_ identifier: String, at bundle: URL) throws {
    let infoPlist = bundle
        .appendingPathComponent("Contents", isDirectory: true)
        .appendingPathComponent("Info.plist")
    try writePropertyList(["CFBundleIdentifier": identifier], to: infoPlist)
}

private func writePropertyList(_ value: Any, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
    try data.write(to: url, options: .atomic)
}
