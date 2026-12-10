import SwiftUI

/// The top of the Defense editor: whose Defense it is (the Student, their Group or Subgroup) and which attempt the
/// editor holds: a new one, or a saved one being edited.
struct EditorHeader: View {
    let studentName: String
    /// "21-1", "21-1/1" or "ИП-21 / 1" (`GroupChoice.label`); nil when the phone no longer knows it.
    let groups: String?
    /// "New Defense · Attempt 3" or "Editing Attempt 1 · 10 Dec 2026" (`modeLine`).
    let modeLine: String
    let isNew: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(studentName)
                .font(.headline)
            if let groups {
                Text(groups)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        Label {
            Text(verbatim: modeLine)
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: isNew ? "plus.circle.fill" : "pencil.circle.fill")
                .foregroundStyle(.tint)
        }
        .font(.subheadline.weight(.semibold))
        .accessibilityElement(children: .combine)
    }

    /// Says whether the editor records a new attempt (and its number) or edits a saved one (its number and day).
    static func modeLine(isNew: Bool, attempt: Int, date: String) -> String {
        isNew ? String(localized: "New Defense · Attempt \(attempt)") : String(localized: "Editing Attempt \(attempt) · \(date)")
    }
}
