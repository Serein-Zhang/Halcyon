import Combine
import Observation

/// One independently observable sampling value. The producer mutates in place so history buffers
/// stay uniquely owned unless a reader deliberately retains a snapshot. The publisher witness is
/// nonisolated for Combine; sampling state and operations remain isolated to the main actor.
package final class SampledValue<Value>: ObservableObject {
    package let objectWillChange = ObservableObjectPublisher()
    @MainActor
    private var storage: Value
    @MainActor
    private let tracking: (any SampleReadTracking)?

    @MainActor
    package init(_ value: Value) {
        storage = value
        if #available(macOS 14, *) {
            tracking = SampleReadRegistrar()
        } else {
            tracking = nil
        }
    }

    @MainActor
    package var value: Value {
        _read {
            tracking?.access()
            yield storage
        }
    }

    @MainActor
    package func modify(_ update: (inout Value) -> Void) {
        objectWillChange.send()
        tracking?.willChange()
        update(&storage)
        tracking?.didChange()
    }

    @MainActor
    package func update(to value: Value) where Value: Equatable {
        guard value != storage else { return }
        modify { $0 = value }
    }
}

/// The Combine feed works on macOS 13. Newer SwiftUI also tracks reads through the original
/// model getters, so those callers keep refreshing without subscribing to unrelated samples.
@MainActor
private protocol SampleReadTracking: AnyObject {
    func access()
    func willChange()
    func didChange()
}

@available(macOS 14, *)
@MainActor
private final class SampleReadRegistrar: Observable, SampleReadTracking {
    private let registrar = ObservationRegistrar()
    private var dependency: Void { () }

    func access() { registrar.access(self, keyPath: \.dependency) }
    func willChange() { registrar.willSet(self, keyPath: \.dependency) }
    func didChange() { registrar.didSet(self, keyPath: \.dependency) }
}
