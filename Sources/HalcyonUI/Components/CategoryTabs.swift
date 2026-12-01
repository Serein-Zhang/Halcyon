import SwiftUI

/// Content-sized navigation for settings. The rail keeps its identity while the page changes.
package struct CategoryTabs<Value: Hashable>: View {
    let title: String
    let options: [SegmentedControl<Value>.Option]
    @Binding var selection: Value

    package init(
        _ title: String, options: [SegmentedControl<Value>.Option], selection: Binding<Value>
    ) {
        self.title = title
        self.options = options
        self._selection = selection
    }

    package var body: some View {
        SlidingSelectionRail(
            title: title, options: options, selection: $selection, contentWidth: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
