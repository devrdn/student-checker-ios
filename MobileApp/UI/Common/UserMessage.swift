import Foundation

/// What the teacher reads about a failure, and the one thing that may fix it.
struct UserMessage: Equatable {
    enum Action: Equatable {
        case signIn
        case openSpreadsheet
    }

    let text: LocalizedStringResource
    let action: Action?

    init(_ text: LocalizedStringResource, action: Action? = nil) {
        self.text = text
        self.action = action
    }

    /// The message for an error from the session, the Sheets adapter or the Google account.
    static func `for`(_ error: any Error) -> UserMessage {
        switch error {
        case let error as GatewayError: forGateway(error)
        case let error as TeacherSessionError: forSession(error)
        case GoogleAccountError.sheetsAccessNotGranted:
            UserMessage("Allow access to Google Sheets when you sign in.", action: .signIn)
        default: generic
        }
    }

    private static let generic = UserMessage("Something went wrong. Try again.")

    private static func forGateway(_ error: GatewayError) -> UserMessage {
        switch error {
        case .offline:
            UserMessage("You're offline. Changes will sync when you're back online.")
        case .notSignedIn:
            UserMessage("Sign in to Google to sync.", action: .signIn)
        case .sheetNotFound(let name):
            UserMessage("The sheet “\(name)” is missing. Rename it back in Google Sheets.", action: .openSpreadsheet)
        case .spreadsheetNotFound:
            UserMessage("The spreadsheet can't be found. It may have been deleted.")
        case .permissionDenied:
            UserMessage("You don't have access to this spreadsheet.")
        case .rateLimited, .temporarilyUnavailable:
            UserMessage("Google Sheets is busy. The app will try again shortly.")
        case .rejected, .indexOutOfRange:
            UserMessage("Google Sheets refused a change. Open the spreadsheet to check it.", action: .openSpreadsheet)
        }
    }

    /// No `default`: a new case must get a message here (or be listed as one the screens handle themselves).
    private static func forSession(_ error: TeacherSessionError) -> UserMessage {
        switch error {
        case .sheetLayoutDamaged(let title):
            // Most likely the teacher's own sheet under a Group sheet's title, rather than the app's sheet edited.
            UserMessage("The sheet “\(title)” isn't laid out by Student Checker. If it's your own sheet, rename it; otherwise restore its first two rows.",
                        action: .openSpreadsheet)
        case .unknownStudent, .unknownWork:
            UserMessage("A change refers to a Student or Work that's no longer in the spreadsheet.", action: .openSpreadsheet)
        case .secondIndividualWork:
            UserMessage("A Subject can have only one Individual Work.")
        case .emptyName:
            UserMessage("Enter a name.")
        case .duplicateSubjectName:
            UserMessage("A Subject with this name already exists.")
        case .emptyQuestion:
            UserMessage("Enter the question.")
        case .alreadyConnected:
            UserMessage("This Subject is already connected.")
        case .notConnected:
            UserMessage("Connect the Subject to a spreadsheet first.")
        case .emptyGroup:
            UserMessage("Enter a Group.")
        case .studentHasPendingChanges:
            UserMessage("Sync this Student's Defenses first.")
        // The screens prevent these or handle them themselves (removing a Subject with pending changes asks first).
        case .invalidGrade, .invalidScore, .unknownQuestion, .unknownDefense, .unknownSubject, .hasPendingChanges:
            generic
        }
    }
}
