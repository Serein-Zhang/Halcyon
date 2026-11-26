// Direct (website) edition only; App Store builds (`-DAPP_STORE`) install no helper.
#if !APP_STORE
internal import CSMC
import Darwin
import Dispatch
import Foundation
import Security

package enum HelperInstallStatus: Equatable, Sendable {
    case notInstalled, outdated, installed
}

package enum PrivilegedOperation: Sendable {
    case install, uninstall
}

/// Installs the resident helper as a LaunchDaemon through one authorized launch of the app's
/// own executable (`--install-helper` / `--uninstall-helper`), which does the work as root.
package enum HelperInstallation {
    private static let executableSuffix = "/Contents/MacOS/SereinFan"
    private static let helperDirectory = "/Library/PrivilegedHelperTools"

    /// Read-only and unprivileged. Checks the installed helper and its launch arguments against
    /// this app; call it at launch, after (un)installing and after an XPC failure only.
    ///
    /// The installed helper counts as current when it satisfies the bundled helper's designated
    /// requirement, so a rebuild signed by the same certificate keeps working without a new
    /// password. Under ad-hoc signing that requirement is the cdhash, so any rebuild is outdated.
    /// Protocol changes are caught at runtime through `HelperReply.protocolVersion`.
    package static func status(appBundle: Bundle = .main) -> HelperInstallStatus {
        let files = FileManager.default
        guard files.fileExists(atPath: FanHelper.launchDaemonPlistPath),
            files.fileExists(atPath: FanHelper.installedHelperPath)
        else { return .notInstalled }
        let bundled = appBundle.bundleURL.appendingPathComponent(
            FanHelper.bundledHelperRelativePath
        ).path
        guard helper(atPath: FanHelper.installedHelperPath, satisfiesRequirementOf: bundled),
            let plist = files.contents(atPath: FanHelper.launchDaemonPlistPath),
            let properties = try? PropertyListSerialization.propertyList(from: plist, format: nil)
                as? [String: Any],
            let arguments = properties["ProgramArguments"] as? [String],
            let requirement = try? designatedRequirementOfSelf(),
            arguments == programArguments(requirement: requirement)
        else { return .outdated }
        return .installed
    }

    private static func helper(atPath installed: String, satisfiesRequirementOf bundled: String)
        -> Bool
    {
        var bundledCode: SecStaticCode?
        var requirement: SecRequirement?
        var installedCode: SecStaticCode?
        guard
            SecStaticCodeCreateWithPath(URL(fileURLWithPath: bundled) as CFURL, [], &bundledCode)
                == errSecSuccess,
            let bundledCode,
            SecCodeCopyDesignatedRequirement(bundledCode, [], &requirement) == errSecSuccess,
            let requirement,
            SecStaticCodeCreateWithPath(
                URL(fileURLWithPath: installed) as CFURL, [], &installedCode) == errSecSuccess,
            let installedCode
        else { return false }
        return SecStaticCodeCheckValidity(
            installedCode, SecCSFlags(rawValue: kSecCSStrictValidate), requirement)
            == errSecSuccess
    }

    package static func install() async throws {
        try await inBackground {
            try launchPrivileged(
                argument: "--install-helper",
                prompt: String(localized: "折扇需要安装后台助手。之后切换风扇模式不再需要密码。"),
                incomplete: String(localized: "后台助手安装未完成"))
        }
    }

    package static func uninstall() async throws {
        try await inBackground {
            try launchPrivileged(
                argument: "--uninstall-helper", prompt: String(localized: "折扇需要移除后台助手。"),
                incomplete: String(localized: "后台助手卸载未完成"))
        }
    }

    /// Runs in the root one-shot process. Prints `OK` or `ERROR <reason>` as its last line.
    package static func runPrivileged(_ operation: PrivilegedOperation) -> Int32 {
        let code: Int32
        do {
            guard geteuid() == 0, CSMCVerifyPrivilegedLaunch() == errAuthorizationSuccess else {
                print("ERROR 未收到有效的管理员授权") // localization-ignore: privileged process wire output
                fflush(nil)
                return EX_NOPERM
            }
            switch operation {
            case .install: try installAsRoot()
            case .uninstall: try uninstallAsRoot()
            }
            print("OK")
            code = EXIT_SUCCESS
        } catch {
            // Keep the reason on one line: the app reads only the last line.
            let raw = (error as? InstallationError)?.message ?? error.localizedDescription
            let reason = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
            print("ERROR \(reason)")
            code = EX_SOFTWARE
        }
        fflush(nil)
        return code
    }

    /// The running code's designated requirement; `cdhash H"…"` for an ad-hoc signature.
    package static func designatedRequirementOfSelf() throws -> String {
        var code: SecCode?
        var status = SecCodeCopySelf([], &code)
        guard status == errSecSuccess, let code else {
            throw securityFailure("无法读取折扇自身的签名", status) // localization-ignore: privileged error identifier
        }
        var staticCode: SecStaticCode?
        status = SecCodeCopyStaticCode(code, [], &staticCode)
        guard status == errSecSuccess, let staticCode else {
            throw securityFailure("无法读取折扇自身的签名", status) // localization-ignore: privileged error identifier
        }
        var requirement: SecRequirement?
        status = SecCodeCopyDesignatedRequirement(staticCode, [], &requirement)
        guard status == errSecSuccess, let requirement else {
            throw securityFailure("无法读取折扇的指定要求", status) // localization-ignore: privileged error identifier
        }
        var text: CFString?
        status = SecRequirementCopyString(requirement, [], &text)
        guard status == errSecSuccess, let text else {
            throw securityFailure("无法读取折扇的指定要求", status) // localization-ignore: privileged error identifier
        }
        return text as String
    }

    private static func programArguments(requirement: String) -> [String] {
        [FanHelper.installedHelperPath, FanHelper.clientRequirementArgument, requirement]
    }

    private static func inBackground(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    // MARK: Unprivileged side

    private static func launchPrivileged(argument: String, prompt: String, incomplete: String)
        throws
    {
        let path = try appExecutablePath()
        let validation = CSMCValidateExecutable(path)
        guard validation == errSecSuccess else {
            throw securityFailure("无法验证折扇可执行文件的签名", validation) // localization-ignore: error identifier
        }
        var reference: AuthorizationRef?
        let created = AuthorizationCreate(nil, nil, [], &reference)
        guard created == errAuthorizationSuccess, let authorization = reference else {
            if let reference { AuthorizationFree(reference, [.destroyRights]) }
            throw securityFailure("无法创建管理员授权", created) // localization-ignore: error identifier
        }
        defer { AuthorizationFree(authorization, [.destroyRights]) }
        let authorized = CSMCAuthorize(authorization, path, prompt)
        guard authorized == errAuthorizationSuccess else {
            if authorized == errAuthorizationCanceled { throw InstallationError("已取消管理员授权。") } // localization-ignore: error identifier
            throw securityFailure("管理员授权未完成", authorized) // localization-ignore: error identifier
        }
        var pipe: UnsafeMutablePointer<FILE>?
        let launched = CSMCLaunchPrivileged(authorization, path, argument, &pipe)
        guard launched == errAuthorizationSuccess, let pipe else {
            if let pipe { fclose(pipe) }
            throw securityFailure("无法以管理员身份启动折扇", launched) // localization-ignore: error identifier
        }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        repeat {
            let count = fread(&buffer, 1, buffer.count, pipe)
            output.append(contentsOf: buffer[..<count])
        } while feof(pipe) == 0 && ferror(pipe) == 0
        fclose(pipe)

        let last = String(decoding: output, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        if last == "OK" { return }
        if let last, last.hasPrefix("ERROR ") { throw InstallationError(String(last.dropFirst(6))) }
        throw InstallationError(incomplete)
    }

    private static func appExecutablePath() throws -> String {
        let bundle = Bundle.main
        guard bundle.bundleIdentifier == FanHelper.appBundleIdentifier,
            bundle.bundleURL.pathExtension.lowercased() == "app",
            let executable = bundle.executableURL, executable.lastPathComponent == "SereinFan"
        else { throw InstallationError("后台助手只能从已签名的折扇应用安装。") } // localization-ignore: error identifier
        let path = executable.resolvingSymlinksInPath().path
        let expected = bundle.bundleURL.resolvingSymlinksInPath().path + executableSuffix
        guard path.hasPrefix("/"), path == expected, geteuid() != 0 else {
            throw InstallationError("安装后台助手需要未提权的折扇应用及其固定的可执行文件。") // localization-ignore: error identifier
        }
        return path
    }

    // MARK: Root side

    private static func installAsRoot() throws {
        let bundle = try ownBundlePath()
        var code: SecCode?
        var status = SecCodeCopySelf([], &code)
        guard status == errSecSuccess, let code else {
            throw securityFailure("无法读取折扇自身的签名", status) // localization-ignore: privileged error identifier
        }
        status = SecCodeCheckValidity(code, [], nil)
        guard status == errSecSuccess else { throw securityFailure("折扇自身的签名无效", status) } // localization-ignore: privileged error identifier
        let requirement = try designatedRequirementOfSelf()

        let source = bundle + "/" + FanHelper.bundledHelperRelativePath
        var helperCode: SecStaticCode?
        status = SecStaticCodeCreateWithPath(URL(fileURLWithPath: source) as CFURL, [], &helperCode)
        guard status == errSecSuccess, let helperCode else {
            throw securityFailure("找不到随附的后台助手", status) // localization-ignore: privileged error identifier
        }
        status = SecStaticCodeCheckValidity(
            helperCode, SecCSFlags(rawValue: kSecCSStrictValidate), nil)
        guard status == errSecSuccess else { throw securityFailure("随附的后台助手签名无效", status) } // localization-ignore: privileged error identifier
        let helper = try Data(contentsOf: URL(fileURLWithPath: source))

        _ = launchctl(["bootout", "system/\(FanHelper.label)"])
        try ensureHelperDirectory()
        try replace(FanHelper.installedHelperPath, with: helper, mode: 0o755)
        let properties: [String: Any] = [
            "Label": FanHelper.label,
            "ProgramArguments": programArguments(requirement: requirement),
            "MachServices": [FanHelper.label: true],
            "KeepAlive": ["SuccessfulExit": false],
            "AssociatedBundleIdentifiers": [FanHelper.appBundleIdentifier],
        ]
        let plist = try PropertyListSerialization.data(
            fromPropertyList: properties, format: .xml, options: 0)
        try replace(FanHelper.launchDaemonPlistPath, with: plist, mode: 0o644)

        let bootstrap = launchctl(["bootstrap", "system", FanHelper.launchDaemonPlistPath])
        guard bootstrap.status == 0 else {
            throw InstallationError(
                bootstrap.error.isEmpty
                    ? "launchctl bootstrap 失败（退出码 \(bootstrap.status)）" : bootstrap.error) // localization-ignore: privileged error identifier
        }
    }

    private static func uninstallAsRoot() throws {
        _ = launchctl(["bootout", "system/\(FanHelper.label)"])
        for path in [FanHelper.launchDaemonPlistPath, FanHelper.installedHelperPath] {
            guard unlink(path) == 0 || errno == ENOENT else { throw posixFailure("无法删除 \(path)") } // localization-ignore: privileged error identifier
        }
    }

    /// The bundle containing this process's real executable, from the kernel rather than argv.
    private static func ownBundlePath() throws -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(getpid(), &buffer, UInt32(buffer.count)) > 0,
            let resolved = realpath(buffer, nil)
        else { throw posixFailure("无法确定折扇可执行文件的位置") } // localization-ignore: privileged error identifier
        defer { free(resolved) }
        let path = String(cString: resolved)
        guard path.hasSuffix(executableSuffix) else {
            throw InstallationError("折扇可执行文件不在应用包内：\(path)") // localization-ignore: privileged error identifier
        }
        let bundle = String(path.dropLast(executableSuffix.count))
        guard bundle.hasSuffix(".app") else { throw InstallationError("折扇不在 .app 应用包内：\(bundle)") } // localization-ignore: privileged error identifier
        return bundle
    }

    private static func ensureHelperDirectory() throws {
        var info = stat()
        if lstat(helperDirectory, &info) == 0 {
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
                throw InstallationError("\(helperDirectory) 不是目录。") // localization-ignore: privileged error identifier
            }
            return
        }
        guard errno == ENOENT else { throw posixFailure("无法检查 \(helperDirectory)") } // localization-ignore: privileged error identifier
        guard mkdir(helperDirectory, 0o755) == 0, chown(helperDirectory, 0, 0) == 0,
            chmod(helperDirectory, 0o755) == 0
        else { throw posixFailure("无法创建 \(helperDirectory)") } // localization-ignore: privileged error identifier
    }

    /// Writes a root:wheel file beside `path`, syncs it, then renames it over `path`.
    private static func replace(_ path: String, with data: Data, mode: mode_t) throws {
        let temporary = path + ".new"
        guard unlink(temporary) == 0 || errno == ENOENT else {
            throw posixFailure("无法清理 \(temporary)") // localization-ignore: privileged error identifier
        }
        let descriptor = open(temporary, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, mode)
        guard descriptor >= 0 else { throw posixFailure("无法创建 \(temporary)") } // localization-ignore: privileged error identifier
        var renamed = false
        defer { if !renamed { unlink(temporary) } }
        do {
            defer { close(descriptor) }
            guard fchown(descriptor, 0, 0) == 0, fchmod(descriptor, mode) == 0 else {
                throw posixFailure("无法设置 \(temporary) 的属主或权限") // localization-ignore: privileged error identifier
            }
            try data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let written = Darwin.write(
                        descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw posixFailure("无法写入 \(temporary)") // localization-ignore: privileged error identifier
                    }
                    offset += written
                }
            }
            guard fsync(descriptor) == 0 else { throw posixFailure("无法同步 \(temporary)") } // localization-ignore: privileged error identifier
        }
        guard rename(temporary, path) == 0 else { throw posixFailure("无法替换 \(path)") } // localization-ignore: privileged error identifier
        renamed = true
    }

    private static func launchctl(_ arguments: [String]) -> (status: Int32, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
        return (process.terminationStatus, text)
    }

    private static func securityFailure(_ operation: String, _ status: OSStatus)
        -> InstallationError
    {
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return InstallationError("\(operation)：\(detail) (\(status))")
    }

    private static func posixFailure(_ operation: String, _ code: Int32 = errno)
        -> InstallationError
    {
        InstallationError("\(operation)：\(String(cString: strerror(code))) (\(code))")
    }
}

private struct InstallationError: LocalizedError {
    let message: String
    var errorDescription: String? { Self.localized(message) }

    init(_ message: String) { self.message = message }

    private static let patterns: [NSRegularExpression] = [
        #"^(.+)：(.+) \((-?[0-9]+)\)$"#, // localization-ignore: privileged wire format
        #"^launchctl bootstrap 失败（退出码 (-?[0-9]+)）$"#, // localization-ignore: privileged error pattern
        #"^折扇可执行文件不在应用包内：(.+)$"#, // localization-ignore: privileged error pattern
        #"^折扇不在 \.app 应用包内：(.+)$"#, // localization-ignore: privileged error pattern
        #"^(.+) 不是目录。$"#, // localization-ignore: privileged error pattern
        #"^无法删除 (.+)$"#, // localization-ignore: privileged error pattern
        #"^无法检查 (.+)$"#, // localization-ignore: privileged error pattern
        #"^无法创建 (.+)$"#, // localization-ignore: privileged error pattern
        #"^无法清理 (.+)$"#, // localization-ignore: privileged error pattern
        #"^无法设置 (.+) 的属主或权限$"#, // localization-ignore: privileged error pattern
        #"^无法写入 (.+)$"#, // localization-ignore: privileged error pattern
        #"^无法同步 (.+)$"#, // localization-ignore: privileged error pattern
        #"^无法替换 (.+)$"#, // localization-ignore: privileged error pattern
    ].map { try! NSRegularExpression(pattern: $0) }

    private static func localized(_ message: String) -> String {
        switch message {
        case "未收到有效的管理员授权": return String(localized: "未收到有效的管理员授权") // localization-ignore: privileged error identifier
        case "已取消管理员授权。": return String(localized: "已取消管理员授权。") // localization-ignore: error identifier
        case "无法读取折扇自身的签名": return String(localized: "无法读取折扇自身的签名") // localization-ignore: privileged error identifier
        case "无法读取折扇的指定要求": return String(localized: "无法读取折扇的指定要求") // localization-ignore: privileged error identifier
        case "无法验证折扇可执行文件的签名": return String(localized: "无法验证折扇可执行文件的签名") // localization-ignore: error identifier
        case "无法创建管理员授权": return String(localized: "无法创建管理员授权") // localization-ignore: error identifier
        case "管理员授权未完成": return String(localized: "管理员授权未完成") // localization-ignore: error identifier
        case "无法以管理员身份启动折扇": return String(localized: "无法以管理员身份启动折扇") // localization-ignore: error identifier
        case "后台助手只能从已签名的折扇应用安装。": return String(localized: "后台助手只能从已签名的折扇应用安装。") // localization-ignore: error identifier
        case "安装后台助手需要未提权的折扇应用及其固定的可执行文件。": // localization-ignore: error identifier
            return String(localized: "安装后台助手需要未提权的折扇应用及其固定的可执行文件。")
        case "折扇自身的签名无效": return String(localized: "折扇自身的签名无效") // localization-ignore: privileged error identifier
        case "找不到随附的后台助手": return String(localized: "找不到随附的后台助手") // localization-ignore: privileged error identifier
        case "随附的后台助手签名无效": return String(localized: "随附的后台助手签名无效") // localization-ignore: privileged error identifier
        case "无法确定折扇可执行文件的位置": return String(localized: "无法确定折扇可执行文件的位置") // localization-ignore: privileged error identifier
        default: break
        }
        let range = NSRange(message.startIndex..., in: message)
        for (index, pattern) in patterns.enumerated() {
            guard let match = pattern.firstMatch(in: message, range: range) else { continue }
            let values = (1..<match.numberOfRanges).map { group -> String in
                guard let range = Range(match.range(at: group), in: message) else { return "" }
                return String(message[range])
            }
            switch index {
            case 0:
                let operation = localized(values[0])
                guard operation != values[0] || isKnownOperation(values[0]) else { continue }
                return String(localized: "\(operation)：\(values[1]) (\(values[2]))")
            case 1: return String(localized: "launchctl bootstrap 失败（退出码 \(values[0])）")
            case 2: return String(localized: "折扇可执行文件不在应用包内：\(values[0])")
            case 3: return String(localized: "折扇不在 .app 应用包内：\(values[0])")
            case 4: return String(localized: "\(values[0]) 不是目录。")
            case 5: return String(localized: "无法删除 \(values[0])")
            case 6: return String(localized: "无法检查 \(values[0])")
            case 7: return String(localized: "无法创建 \(values[0])")
            case 8: return String(localized: "无法清理 \(values[0])")
            case 9: return String(localized: "无法设置 \(values[0]) 的属主或权限")
            case 10: return String(localized: "无法写入 \(values[0])")
            case 11: return String(localized: "无法同步 \(values[0])")
            case 12: return String(localized: "无法替换 \(values[0])")
            default: break
            }
        }
        return message
    }

    /// On the Chinese development language, a known operation can legitimately be unchanged.
    private static func isKnownOperation(_ operation: String) -> Bool {
        switch operation {
        case "无法读取折扇自身的签名", "无法读取折扇的指定要求", // localization-ignore: privileged error identifiers
             "无法验证折扇可执行文件的签名", "无法创建管理员授权", // localization-ignore: privileged error identifiers
             "管理员授权未完成", "无法以管理员身份启动折扇", "折扇自身的签名无效", // localization-ignore: privileged error identifiers
             "找不到随附的后台助手", "随附的后台助手签名无效", "无法确定折扇可执行文件的位置": // localization-ignore: privileged error identifiers
            return true
        default:
            let range = NSRange(operation.startIndex..., in: operation)
            return patterns[5...].contains { $0.firstMatch(in: operation, range: range) != nil }
        }
    }
}
#endif
