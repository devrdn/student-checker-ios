import SwiftUI

/// One Student in the Group roster: their name, which opens their screen, over a chip per Work that starts a new
/// Defense. The chips wrap onto more lines instead of scrolling sideways.
struct RosterRowView: View {
    let row: RosterRow
    let openStudent: () -> Void
    let openWork: (Work) -> Void
    let removeStudent: () -> Void
    /// The one width of every chip in the roster (`WorkChip.sharedWidth`); nil lets each chip take its own.
    var chipWidth: CGFloat? = nil
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: openStudent) {
                HStack(spacing: 8) {
                    Text(row.student.fullName)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                    if row.hasPendingChanges {
                        Image(systemName: "icloud.and.arrow.up")
                            .foregroundStyle(Color.secondary)
                            .accessibilityLabel("Waiting to sync")
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: minHeight)
                .contentShape(.rect)
            }
            .buttonStyle(RowButtonStyle())
            // The name alone, so the row reads (and is found) by it; the pending marker follows as the value.
            .accessibilityLabel(Text(verbatim: row.student.fullName))
            .accessibilityValue(row.hasPendingChanges ? Text("Waiting to sync") : Text(verbatim: ""))
            .accessibilityHint("Opens the Student")
            WrappingRow(spacing: 8, itemWidth: chipWidth) {
                ForEach(row.marks) { mark in
                    WorkChip(mark: mark) { openWork(mark.work) }
                }
            }
            .padding(.bottom, 4)
        }
        .contextMenu {
            Button("Open Student", systemImage: "person.crop.circle", action: openStudent)
            // A Student with changes waiting cannot be removed until they sync.
            Button("Remove Student", systemImage: "person.crop.circle.badge.minus", role: .destructive, action: removeStudent)
                .disabled(row.hasPendingChanges)
        }
    }
}
