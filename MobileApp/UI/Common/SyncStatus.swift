import SwiftUI

/// How a Subject's syncing reads on screen (UX item 7): what fixes itself (offline, Google busy) and changes merely
/// waiting are one quiet line; only a problem the teacher must fix gets the banner.
enum SyncStatus {
    /// The quiet line for the Subject, or nil when there is nothing to say (or the banner says it).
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
        case (0, _): return nil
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

    /// The line's symbol: no connection to the spreadsheet for now, or changes on their way to it.
    fileprivate static func symbol(error: (any Error)?, syncsAutomatically: Bool) -> String {
        error != nil || !syncsAutomatically ? "icloud.slash" : "icloud.and.arrow.up"
    }
}

/// `SyncStatus.line` in the secondary style; shows nothing when there is no line.
struct SyncStatusLine: View {
    let error: (any Error)?
    let pending: Int
    let syncsAutomatically: Bool

    var body: some View {
        if let line = SyncStatus.line(error: error, pending: pending, syncsAutomatically: syncsAutomatically) {
            Label {
                Text(line)
            } icon: {
                Image(systemName: SyncStatus.symbol(error: error, syncsAutomatically: syncsAutomatically))
            }
            .font(.subheadline)
            // Not the hierarchical `.secondary`: in a list header, which is secondary already, it would dim twice.
            .foregroundStyle(Color.secondary)
        }
    }
}
