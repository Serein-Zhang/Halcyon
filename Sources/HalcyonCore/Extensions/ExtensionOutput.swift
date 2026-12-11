import CoreFoundation
import Foundation

package struct ExtensionOutput: Sendable, Equatable, Encodable {
    package let status: ExtensionOutputStatus
    package let summary: String?
    package let items: [ExtensionOutputItem]
    package let skippedItemCount: Int

    private enum CodingKeys: String, CodingKey {
        case schema
        case status
        case summary
        case items
        case skippedItemCount
    }

    package static func parse(_ data: Data) throws -> Self {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ExtensionOutputError.invalidJSON
        }

        guard let object = root as? [String: Any] else {
            throw ExtensionOutputError.invalidTopLevel
        }
        guard let schema = object["schema"], isSchemaOne(schema) else {
            throw ExtensionOutputError.unsupportedSchema
        }

        let status: ExtensionOutputStatus
        if let rawStatus = object["status"] {
            guard let name = rawStatus as? String,
                  let parsedStatus = ExtensionOutputStatus(rawValue: name) else {
                throw ExtensionOutputError.invalidTopLevel
            }
            status = parsedStatus
        } else {
            status = .unknown
        }

        let summary: String?
        if let rawSummary = object["summary"] {
            guard let text = rawSummary as? String else {
                throw ExtensionOutputError.invalidTopLevel
            }
            summary = truncate(text, to: Limits.summary)
        } else {
            summary = nil
        }

        let rawItems: [Any]
        if let value = object["items"] {
            guard let array = value as? [Any] else {
                throw ExtensionOutputError.invalidTopLevel
            }
            rawItems = array
        } else {
            rawItems = []
        }

        let parsedItemCount = min(rawItems.count, Limits.items)
        var parsedItems: [ExtensionOutputItem] = []
        parsedItems.reserveCapacity(parsedItemCount)
        var skippedItemCount = rawItems.count - parsedItemCount
        var actionIDs = Set<String>()

        for rawItem in rawItems.prefix(parsedItemCount) {
            guard let item = parseItem(rawItem, actionIDs: &actionIDs) else {
                skippedItemCount += 1
                continue
            }
            parsedItems.append(item)
        }

        return Self(
            status: status,
            summary: summary,
            items: parsedItems,
            skippedItemCount: skippedItemCount
        )
    }

    private init(
        status: ExtensionOutputStatus,
        summary: String?,
        items: [ExtensionOutputItem],
        skippedItemCount: Int
    ) {
        self.status = status
        self.summary = summary
        self.items = items
        self.skippedItemCount = skippedItemCount
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .schema)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(summary, forKey: .summary)
        try container.encode(items, forKey: .items)
        try container.encode(skippedItemCount, forKey: .skippedItemCount)
    }

    private enum Limits {
        static let items = 50
        static let rows = 50
        static let summary = 40
        static let label = 100
        static let value = 256
        static let unit = 32
        static let detail = 500
        static let text = 2_000
        static let title = 120
        static let confirm = 500
    }

    private static func isSchemaOne(_ value: Any) -> Bool {
        guard let number = jsonNumber(value) else { return false }
        return number.doubleValue == 1
    }

    private static func jsonNumber(_ value: Any) -> NSNumber? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        return number
    }

    private static func parseValue(_ rawValue: Any?) -> ExtensionOutputValue? {
        guard let rawValue else { return nil }
        if rawValue is NSNull {
            return .unknown
        }
        if let text = rawValue as? String {
            return .string(truncate(text, to: Limits.value))
        }
        guard let number = jsonNumber(rawValue) else { return nil }
        let value = number.doubleValue
        guard value.isFinite else { return nil }
        return .number(value)
    }

    private static func parseItem(
        _ rawItem: Any,
        actionIDs: inout Set<String>
    ) -> ExtensionOutputItem? {
        guard let object = rawItem as? [String: Any],
              let type = object["type"] as? String else {
            return nil
        }

        switch type {
        case "value":
            guard let rawLabel = object["label"] as? String,
                  let value = parseValue(object["value"]) else {
                return nil
            }
            let unit: String?
            if let rawUnit = object["unit"] {
                guard let text = rawUnit as? String else { return nil }
                unit = truncate(text, to: Limits.unit)
            } else {
                unit = nil
            }
            let parsedStatus = parseOptionalStatus(from: object)
            guard parsedStatus.isValid else { return nil }
            return .value(
                label: truncate(rawLabel, to: Limits.label),
                value: value,
                unit: unit,
                status: parsedStatus.value
            )

        case "meter":
            guard let rawLabel = object["label"] as? String,
                  let value = parseValue(object["value"]) else {
                return nil
            }
            switch value {
            case .number(let number):
                guard (0...1).contains(number) else { return nil }
            case .unknown:
                break
            case .string:
                return nil
            }
            let detail: String?
            if let rawDetail = object["detail"] {
                guard let text = rawDetail as? String else { return nil }
                detail = truncate(text, to: Limits.detail)
            } else {
                detail = nil
            }
            let parsedStatus = parseOptionalStatus(from: object)
            guard parsedStatus.isValid else { return nil }
            return .meter(
                label: truncate(rawLabel, to: Limits.label),
                value: value,
                detail: detail,
                status: parsedStatus.value
            )

        case "text":
            guard let rawText = object["text"] as? String else { return nil }
            let secondary = parseOptionalBoolean("secondary", from: object)
            guard secondary.isValid else { return nil }
            return .text(
                text: truncate(rawText, to: Limits.text),
                secondary: secondary.value
            )

        case "list":
            guard let rawRows = object["rows"] as? [Any] else { return nil }
            let rowCount = min(rawRows.count, Limits.rows)
            var rows: [ExtensionOutputRow] = []
            rows.reserveCapacity(rowCount)
            for rawRow in rawRows.prefix(rowCount) {
                guard let row = rawRow as? [String: Any],
                      let rawLabel = row["label"] as? String,
                      let value = parseValue(row["value"]) else {
                    return nil
                }
                let parsedStatus = parseOptionalStatus(from: row)
                guard parsedStatus.isValid else { return nil }
                rows.append(
                    ExtensionOutputRow(
                        label: truncate(rawLabel, to: Limits.label),
                        value: value,
                        status: parsedStatus.value
                    )
                )
            }
            return .list(rows: rows)

        case "action":
            guard let id = object["id"] as? String,
                  ExtensionActionID.isValid(id),
                  let rawTitle = object["title"] as? String else {
                return nil
            }
            let confirm: String?
            if let rawConfirm = object["confirm"] {
                guard let text = rawConfirm as? String else { return nil }
                confirm = truncate(text, to: Limits.confirm)
            } else {
                confirm = nil
            }
            let destructive = parseOptionalBoolean("destructive", from: object)
            guard destructive.isValid, !actionIDs.contains(id) else { return nil }
            actionIDs.insert(id)
            return .actionItem(
                ExtensionOutputAction(
                    id: id,
                    title: truncate(rawTitle, to: Limits.title),
                    confirm: confirm,
                    destructive: destructive.value
                )
            )

        default:
            return nil
        }
    }

    private static func parseOptionalStatus(
        from object: [String: Any]
    ) -> (isValid: Bool, value: ExtensionOutputStatus?) {
        guard let rawStatus = object["status"] else { return (true, nil) }
        guard let name = rawStatus as? String,
              let status = ExtensionOutputStatus(rawValue: name) else {
            return (false, nil)
        }
        return (true, status)
    }

    private static func parseOptionalBoolean(
        _ key: String,
        from object: [String: Any]
    ) -> (isValid: Bool, value: Bool?) {
        guard let rawValue = object[key] else { return (true, nil) }
        guard let number = rawValue as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else {
            return (false, nil)
        }
        return (true, number.boolValue)
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        guard let endIndex = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex),
              endIndex < text.endIndex else {
            return text
        }
        return String(text[..<endIndex])
    }
}

package enum ExtensionOutputStatus: String, Sendable, Equatable, Encodable {
    case ok
    case warn
    case bad
    case unknown

    package func encode(to encoder: Encoder) throws {
        try rawValue.encode(to: encoder)
    }
}

package enum ExtensionOutputValue: Sendable, Equatable, Encodable {
    case number(Double)
    case string(String)
    case unknown

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .unknown:
            try container.encodeNil()
        }
    }
}

package struct ExtensionOutputRow: Sendable, Equatable, Encodable {
    package let label: String
    package let value: ExtensionOutputValue
    package let status: ExtensionOutputStatus?

    private enum CodingKeys: String, CodingKey {
        case label
        case value
        case status
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encode(value, forKey: .value)
        try container.encodeIfPresent(status, forKey: .status)
    }
}

package struct ExtensionOutputAction: Sendable, Equatable, Encodable {
    package let id: String
    package let title: String
    package let confirm: String?
    package let destructive: Bool?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case confirm
        case destructive
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(confirm, forKey: .confirm)
        try container.encodeIfPresent(destructive, forKey: .destructive)
    }
}

package enum ExtensionOutputItem: Sendable, Equatable, Encodable {
    case value(
        label: String,
        value: ExtensionOutputValue,
        unit: String?,
        status: ExtensionOutputStatus?
    )
    case meter(
        label: String,
        value: ExtensionOutputValue,
        detail: String?,
        status: ExtensionOutputStatus?
    )
    case text(text: String, secondary: Bool?)
    case list(rows: [ExtensionOutputRow])
    case actionItem(ExtensionOutputAction)

    package var action: ExtensionOutputAction? {
        guard case .actionItem(let action) = self else { return nil }
        return action
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case label
        case value
        case unit
        case status
        case detail
        case text
        case secondary
        case rows
        case id
        case title
        case confirm
        case destructive
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .value(let label, let value, let unit, let status):
            try container.encode("value", forKey: .type)
            try container.encode(label, forKey: .label)
            try container.encode(value, forKey: .value)
            try container.encodeIfPresent(unit, forKey: .unit)
            try container.encodeIfPresent(status, forKey: .status)

        case .meter(let label, let value, let detail, let status):
            try container.encode("meter", forKey: .type)
            try container.encode(label, forKey: .label)
            try container.encode(value, forKey: .value)
            try container.encodeIfPresent(detail, forKey: .detail)
            try container.encodeIfPresent(status, forKey: .status)

        case .text(let text, let secondary):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
            try container.encodeIfPresent(secondary, forKey: .secondary)

        case .list(let rows):
            try container.encode("list", forKey: .type)
            try container.encode(rows, forKey: .rows)

        case .actionItem(let action):
            try container.encode("action", forKey: .type)
            try container.encode(action.id, forKey: .id)
            try container.encode(action.title, forKey: .title)
            try container.encodeIfPresent(action.confirm, forKey: .confirm)
            try container.encodeIfPresent(action.destructive, forKey: .destructive)
        }
    }
}

package enum ExtensionOutputError: LocalizedError, Sendable, Equatable {
    case invalidJSON
    case invalidTopLevel
    case unsupportedSchema

    package var errorDescription: String? {
        switch self {
        case .invalidJSON:
            String(localized: "扩展输出不是有效的 JSON")
        case .invalidTopLevel:
            String(localized: "扩展输出顶层结构无效")
        case .unsupportedSchema:
            String(localized: "扩展输出的 schema 必须为 1")
        }
    }
}
