import SwiftUI

/// How a Subject's syncing reads on screen (UX item 7): what fixes itself (offline, Google busy) and changes merely
/// waiting are one quiet line; only a problem the teacher must fix gets the banner.
enum SyncStatus {
    /// The quiet line for the Subject, or nil when the banner says it instead. With nothing waiting it still says so
    /// ("All changes synced", "Sync is off"): the line is always there, so the rows under it never move.
    static func line(error: (any Error)?, pending: Int, syncsAutomatically: Bool) -> LocalizedStringResource? {
        if let error {
            guard TeacherSession.isRetryable(error) else { return nil }
            if error as? GatewayError == .offline {
                switch pending {
                case 0: return "Offline"
                case 1: return "Offline · 1 change saved on iPhone"
                default: return "Offline · \(pending) changes saved on iPhone"
                }
            }
            switch pending {
            case 0: return "Waiting for Google Sheets"
            case 1: return "Waiting for Google Sheets · 1 change saved on iPhone"
            default: return "Waiting for Google Sheets · \(pending) changes saved on iPhone"
            }
        }
        switch (pending, syncsAutomatically) {
        case (0, true): return "All changes synced"
        case (0, false): return "Sync is off"
        case (1, false): return "Sync is off · 1 change saved on iPhone"
        case (_, false): return "Sync is off · \(pending) changes saved on iPhone"
        case (1, true): return "1 change waiting to sync"
        default: return "\(pending) changes waiting to sync"
        }
    }

    /// The orange banner is for failures the teacher must fix (sign in, a missing sheet, refused access); one that
    /// goes away by itself has the quiet line instead.
    static func showsBanner(for error: any Error) -> Bool {
        !TeacherSession.isRetryable(error)
    }

    /// The line's symbol: no connection to the spreadsheet for now, changes on their way to it, or all of them there.
    fileprivate static func symbol(error: (any Error)?, pending: Int, syncsAutomatically: Bool) -> String {
        if error != nil || !syncsAutomatically { return "icloud.slash" }
        return pending == 0 ? "checkmark.icloud" : "icloud.and.arrow.up"
    }
}

/// `SyncStatus.line` in the secondary style. When the banner speaks instead, an empty line of the same height keeps
/// the place, so what is under it does not move.
struct SyncStatusLine: View {
    let error: (any Error)?
    let pending: Int
    let syncsAutomatically: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = SyncStatus.line(error: error, pending: pending, syncsAutomatically: syncsAutomatically)
        Label {
            Text(line ?? "All changes synced")
                // One line, so its height is the same whatever it says; at accessibility sizes it may wrap at a space
                // rather than shrink out of reach.
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.75)
        } icon: {
            Image(systemName: SyncStatus.symbol(error: error, pending: pending, syncsAutomatically: syncsAutomatically))
        }
        .font(.subheadline)
        // Not the hierarchical `.secondary`: in a list header, which is secondary already, it would dim twice.
        .foregroundStyle(Color.secondary)
        .opacity(line == nil ? 0 : 1)
        .accessibilityHidden(line == nil)
    }
}
