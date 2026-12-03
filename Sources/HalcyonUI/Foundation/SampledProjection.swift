import HalcyonCore
import SwiftUI

/// Recomputes a small display projection from the live sample, then prevents an unchanged
/// projection from invalidating its rendered subtree.
@MainActor
package struct SampledProjection<Source, Value: Equatable, Content: View>: View {
    @ObservedObject private var source: SampledValue<Source>
    private let key: AnyHashable?
    private let project: (Source) -> Value
    private let content: (Value) -> Content

    package init(
        source: SampledValue<Source>,
        project: @escaping (Source) -> Value,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.init(source: source, storageKey: nil, project: project, content: content)
    }

    package init(
        source: SampledValue<Source>,
        key: some Hashable,
        project: @escaping (Source) -> Value,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.init(
            source: source, storageKey: AnyHashable(key), project: project, content: content)
    }

    private init(
        source: SampledValue<Source>,
        storageKey: AnyHashable?,
        project: @escaping (Source) -> Value,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        _source = ObservedObject(wrappedValue: source)
        self.key = storageKey
        self.project = project
        self.content = content
    }

    package var body: some View {
        ProjectedSampleContent(value: project(source.value), key: key, content: content)
            .equatable()
    }
}

private struct ProjectedSampleContent<Value: Equatable, Content: View>: View, @preconcurrency Equatable {
    let value: Value
    let key: AnyHashable?
    let content: (Value) -> Content

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.value == rhs.value && lhs.key == rhs.key
    }

    var body: some View {
        content(value)
    }
}
