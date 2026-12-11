import CoreFoundation
import Foundation

package struct ExtensionValidationIssue: LocalizedError, Sendable, Equatable {
    package let field: String
    package let reason: String
    package var errorDescription: String? { "\(field): \(reason)" }

    init(_ field: String, _ reason: String) {
        self.field = field
        self.reason = reason
    }
}

package struct ExtensionValidationError: LocalizedError, Sendable, Equatable {
    package let issues: [ExtensionValidationIssue]
    package var errorDescription: String? { issues.map(\.localizedDescription).joined(separator: "\n") }
}

package enum ExtensionActionID {
    package static func isValid(_ value: String) -> Bool {
        (1...64).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 46 || $0 == 95
        }
    }
}

package struct ExtensionManifest: Sendable, Equatable {
    package let schema: Int
    package let id: String
    package let name: String
    package let version: String
    package let description: String?
    package let author: String?
    package let entry: String
    package let arguments: [String]
    package let interval: Int
    package let timeout: Int
    package let readings: Bool
    package let symbol: String?

    package static func decode(_ data: Data, locale: ExtensionLocale) throws -> Self {
        try decode(document(data), locale: locale)
    }

    static func document(_ data: Data) throws -> [String: Any] {
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ExtensionValidationError(issues: [
                .init("manifest.json", String(localized: "清单必须是有效的 JSON 对象。"))
            ])
        }
        return fields
    }

    static func isValidID(_ value: String) -> Bool {
        guard (1...100).contains(value.utf8.count) else { return false }
        var needsAlphanumeric = true
        for byte in value.utf8 {
            if (48...57).contains(byte) || (97...122).contains(byte) {
                needsAlphanumeric = false
            } else if (byte == 45 || byte == 46) && !needsAlphanumeric {
                needsAlphanumeric = true
            } else {
                return false
            }
        }
        return !needsAlphanumeric
    }

    static func decode(_ fields: [String: Any], locale: ExtensionLocale) throws -> Self {
        var issues: [ExtensionValidationIssue] = []
        func text(_ key: String, limit: Int, required: Bool = false) -> String? {
            guard let raw = fields[key] else {
                if required { issues.append(.init(key, String(localized: "缺少必填字段。"))) }
                return nil
            }
            guard let value = raw as? String else {
                issues.append(.init(key, String(localized: "必须是字符串。")))
                return nil
            }
            guard (!required || !value.isEmpty), value.count <= limit else {
                issues.append(.init(key, String(localized: "字符串为空或超过长度上限。")))
                return nil
            }
            return value
        }
        func localized(_ key: String, limit: Int, required: Bool) -> String? {
            if let names = fields[key] as? [String: String], !names.isEmpty {
                guard names.values.allSatisfy({ !$0.isEmpty && $0.count <= limit }) else {
                    issues.append(.init(key, String(localized: "本地化字符串为空或超过长度上限。")))
                    return nil
                }
                return names[locale.rawValue] ?? names["en"] ?? names.min(by: { $0.key < $1.key })?.value
            }
            if !required, fields[key] == nil { return nil }
            if let value = fields[key] as? String, !value.isEmpty, value.count <= limit { return value }
            issues.append(.init(key, String(localized: "必须是非空字符串或非空的语言字典，并符合长度上限。")))
            return nil
        }
        func integer(_ key: String, `default`: Int? = nil) -> Int? {
            guard let raw = fields[key] else { return `default` }
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID()
            else { return nil }
            return Int(exactly: number.doubleValue)
        }
        if integer("schema") != 1 {
            issues.append(.init("schema", String(localized: "清单格式版本必须是整数 1。")))
        }
        let id = fields["id"] as? String ?? ""
        if !isValidID(id) {
            issues.append(.init("id", String(localized: "标识须为小写英文字母和数字，可用单个句点或连字符分隔，最多 100 个字符。")))
        }
        let name = localized("name", limit: 60, required: true)
        let version = text("version", limit: 32, required: true)
        let description = localized("description", limit: 300, required: false)
        let author = text("author", limit: 80)
        let entry = fields["entry"] as? String ?? ""
        if entry.isEmpty || entry.hasPrefix("/") || entry.utf8.contains(0)
            || entry.split(separator: "/").contains("..") {
            issues.append(.init("entry", String(localized: "入口必须是扩展文件夹内的相对路径，不得含有 .. 或空字符。")))
        }
        var arguments: [String] = []
        if let raw = fields["arguments"] {
            if let values = raw as? [String], values.count <= 16,
                values.allSatisfy({ $0.count <= 256 && !$0.utf8.contains(0) }) {
                arguments = values
            } else {
                issues.append(.init("arguments", String(localized: "启动参数必须是字符串数组，最多 16 项，每项最多 256 个字符且不得含有空字符。")))
            }
        }
        let interval = integer("interval", default: 60)
        if !(interval.map { $0 == 0 || (5...86400).contains($0) } ?? false) {
            issues.append(.init("interval", String(localized: "运行间隔必须是整数 0 或 5 至 86400 秒。")))
        }
        let timeout = integer("timeout", default: 10)
        if !(timeout.map { (1...60).contains($0) } ?? false) {
            issues.append(.init("timeout", String(localized: "超时时限必须是 1 至 60 秒的整数。")))
        }
        var readings = false
        if let raw = fields["readings"] {
            if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                readings = number.boolValue
            } else {
                issues.append(.init("readings", String(localized: "必须是布尔值。")))
            }
        }
        let symbol = text("symbol", limit: .max)
        guard issues.isEmpty, let name, let version, let interval, let timeout else {
            throw ExtensionValidationError(issues: issues)
        }
        return Self(schema: 1, id: id, name: name, version: version, description: description,
                    author: author, entry: entry, arguments: arguments, interval: interval,
                    timeout: timeout, readings: readings, symbol: symbol)
    }
}
