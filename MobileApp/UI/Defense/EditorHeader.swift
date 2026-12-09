import SwiftUI

/// The top of the Defense editor: whose Defense it is (the Student, their Group or Subgroup) and their earlier
/// attempts on the Work.
struct EditorHeader: View {
    let studentName: String
    /// "21-1", "21-1/1" or "ИП-21 / 1" (`GroupChoice.label`); nil when the phone no longer knows it.
    let groups: String?
    /// The Student's other Defenses of the Work, oldest first.
    let attempts: [DefenseRecord]
    var timeZone: TimeZone = .current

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
        ForEach(attempts) { defense in
            AttemptRow(record: defense, timeZone: timeZone)
        }
    }
}
