import SwiftUI

/// A text field for a Group that offers the Subject's existing Groups as suggestions while the text isn't one of them.
/// Put it inside a Form section.
struct GroupFields: View {
    @Binding var group: String
    let existingGroups: [String]

    var body: some View {
        TextField("Group", text: $group)
            .autocorrectionDisabled()
        ForEach(suggestions, id: \.self) { suggestion in
            Button(suggestion) { group = suggestion }
        }
    }

    private var suggestions: [String] {
        let typed = group.trimmingCharacters(in: .whitespacesAndNewlines)
        return existingGroups.filter { !$0.isEmpty && $0 != typed && $0.localizedCaseInsensitiveContains(typed) }
    }
}
