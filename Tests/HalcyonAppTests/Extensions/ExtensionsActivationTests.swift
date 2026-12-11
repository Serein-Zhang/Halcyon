import Foundation
import HalcyonPlatform
import HalcyonTestSupport
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite @MainActor
struct ExtensionsActivationTests {
    @Test
    func extensionActivationFollowsModuleSwitch() async throws {
        let supportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HalcyonExtensionsActivation-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: supportDirectory) }
        let paths = ExtensionPaths(supportDirectory: supportDirectory)
        try FileManager.default.createDirectory(
            at: paths.rootDirectory, withIntermediateDirectories: true)

        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.extensions-activation")
        defer { isolatedDefaults.remove() }

        let appModel = AppModel(settings: AppSettings())
        let extensionsModel = ExtensionsModel(defaults: isolatedDefaults.defaults, paths: paths)
        let binding = bindExtensionsActivation(model: appModel, extensionsModel: extensionsModel)

        #expect(appModel.isEnabled(.extensions))
        #expect(extensionsModel.isActive)

        appModel.setModuleEnabled(.extensions, false, defaults: isolatedDefaults.defaults)
        #expect(!extensionsModel.isActive)

        appModel.setModuleEnabled(.extensions, true, defaults: isolatedDefaults.defaults)
        #expect(extensionsModel.isActive)

        binding.cancel()
        await extensionsModel.stopAndWait()
    }
}
