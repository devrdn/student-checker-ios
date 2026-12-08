import SwiftUI

/// What the Defense editor opens on.
enum DefenseEditorMode {
    /// A new Defense; with `focusSearch` the Student search field is focused at once.
    case new(focusSearch: Bool)
    case edit(DefenseRecord)
}

/// Placeholder until the Defense editor is built.
struct DefenseEditor: View {
    let mode: DefenseEditorMode
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Text("Defense")
                .navigationTitle("Defense")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}
