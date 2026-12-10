import Foundation
import Testing
@testable import MobileApp

@MainActor
struct UserMessageTests {
    private static let generic = "Something went wrong. Try again."

    private func text(_ error: any Error) -> String {
        String(localized: UserMessage.for(error).text)
    }

    private func action(_ error: any Error) -> UserMessage.Action? {
        UserMessage.for(error).action
    }

    // MARK: Gateway errors

    @Test func offlineSaysChangesWillSyncLater() {
        #expect(text(GatewayError.offline) == "You're offline. Changes will sync when you're back online.")
        #expect(action(GatewayError.offline) == nil)
    }

    @Test func notSignedInOffersSignIn() {
        #expect(text(GatewayError.notSignedIn) == "Sign in to Google to sync.")
        #expect(action(GatewayError.notSignedIn) == .signIn)
    }

    @Test func missingSheetNamesTheSheetAndOffersTheSpreadsheet() {
        #expect(text(GatewayError.sheetNotFound("Journal")) == "The sheet “Journal” is missing. Rename it back in Google Sheets.")
        #expect(action(GatewayError.sheetNotFound("Journal")) == .openSpreadsheet)
    }

    @Test func missingSpreadsheetSaysItMayHaveBeenDeleted() {
        #expect(text(GatewayError.spreadsheetNotFound) == "The spreadsheet can't be found. It may have been deleted.")
        #expect(action(GatewayError.spreadsheetNotFound) == nil)
    }

    @Test func permissionDeniedSaysThereIsNoAccess() {
        #expect(text(GatewayError.permissionDenied) == "You don't have access to this spreadsheet.")
        #expect(action(GatewayError.permissionDenied) == nil)
    }

    @Test(arguments: [GatewayError.rateLimited, .temporarilyUnavailable])
    func busySheetsSaysTheAppWillTryAgain(error: GatewayError) {
        #expect(text(error) == "Google Sheets is busy. The app will try again shortly.")
        #expect(action(error) == nil)
    }

    @Test(arguments: [GatewayError.rejected("Invalid requests[0]"), .indexOutOfRange])
    func refusedChangeOffersTheSpreadsheet(error: GatewayError) {
        #expect(text(error) == "Google Sheets refused a change. Open the spreadsheet to check it.")
        #expect(action(error) == .openSpreadsheet)
    }

    // MARK: Session errors

    @Test func damagedGroupSheetNamesItAndOffersTheSpreadsheet() {
        let error = TeacherSessionError.sheetLayoutDamaged("Web development-21-1")
        // Most likely the teacher's own sheet under a Group sheet's title: renaming it lets the sync through.
        #expect(text(error) == "The sheet “Web development-21-1” isn't laid out by Student Checker. "
                + "If it's your own sheet, rename it; otherwise restore its first two rows.")
        #expect(action(error) == .openSpreadsheet)
    }

    @Test(arguments: [TeacherSessionError.unknownStudent, .unknownWork])
    func goneStudentOrWorkOffersTheSpreadsheet(error: TeacherSessionError) {
        #expect(text(error) == "A change refers to a Student or Work that's no longer in the spreadsheet.")
        #expect(action(error) == .openSpreadsheet)
    }

    @Test func secondIndividualWorkSaysThereCanBeOnlyOne() {
        #expect(text(TeacherSessionError.secondIndividualWork) == "A Subject can have only one Individual Work.")
        #expect(action(TeacherSessionError.secondIndividualWork) == nil)
    }

    @Test func emptyNameAsksForAName() {
        #expect(text(TeacherSessionError.emptyName) == "Enter a name.")
        #expect(action(TeacherSessionError.emptyName) == nil)
    }

    @Test func duplicateSubjectNameSaysTheNameIsTaken() {
        #expect(text(TeacherSessionError.duplicateSubjectName) == "A Subject with this name already exists.")
        #expect(action(TeacherSessionError.duplicateSubjectName) == nil)
    }

    @Test func emptyQuestionAsksForTheQuestion() {
        #expect(text(TeacherSessionError.emptyQuestion) == "Enter the question.")
        #expect(action(TeacherSessionError.emptyQuestion) == nil)
    }

    @Test func alreadyConnectedSaysSo() {
        #expect(text(TeacherSessionError.alreadyConnected) == "This Subject is already connected.")
        #expect(action(TeacherSessionError.alreadyConnected) == nil)
    }

    @Test func notConnectedAsksToConnectFirst() {
        #expect(text(TeacherSessionError.notConnected) == "Connect the Subject to a spreadsheet first.")
        #expect(action(TeacherSessionError.notConnected) == nil)
    }

    @Test func studentWithPendingChangesAsksToSyncFirst() {
        #expect(text(TeacherSessionError.studentHasPendingChanges) == "Sync this Student's Defenses first.")
        #expect(action(TeacherSessionError.studentHasPendingChanges) == nil)
    }

    @Test func missingGroupAsksForOne() {
        #expect(text(TeacherSessionError.emptyGroup) == "Enter a Group.")
        #expect(action(TeacherSessionError.emptyGroup) == nil)
    }

    // MARK: Account and other errors

    @Test func refusedSheetsAccessOffersSignIn() {
        #expect(text(GoogleAccountError.sheetsAccessNotGranted) == "Allow access to Google Sheets when you sign in.")
        #expect(action(GoogleAccountError.sheetsAccessNotGranted) == .signIn)
    }

    @Test func anyOtherErrorGetsTheGenericMessage() {
        #expect(text(CocoaError(.fileReadCorruptFile)) == Self.generic)
        #expect(action(CocoaError(.fileReadCorruptFile)) == nil)
    }

    @Test(arguments: [
        TeacherSessionError.invalidGrade, .invalidScore, .unknownQuestion, .unknownDefense, .unknownSubject,
        .hasPendingChanges,
    ])
    func excludedSessionErrorsGetTheGenericMessage(error: TeacherSessionError) {
        #expect(text(error) == Self.generic)
        #expect(action(error) == nil)
    }

    /// The mapping switches over `TeacherSessionError` without a default, so a new case cannot compile without a
    /// message; this list keeps the test in step with it.
    @Test func everyTeacherSessionErrorHasAMessage() {
        let all: [TeacherSessionError] = [
            .emptyName, .duplicateSubjectName, .unknownSubject, .notConnected, .alreadyConnected,
            .secondIndividualWork, .unknownWork, .unknownStudent, .unknownQuestion, .unknownDefense,
            .invalidGrade, .invalidScore, .emptyQuestion, .sheetLayoutDamaged("Web development-21-1"), .hasPendingChanges,
            .studentHasPendingChanges, .emptyGroup,
        ]
        // The screens prevent these or handle them themselves.
        let handledByScreens: [TeacherSessionError] = [
            .invalidGrade, .invalidScore, .unknownQuestion, .unknownDefense, .unknownSubject, .hasPendingChanges,
        ]
        for error in all where !handledByScreens.contains(error) {
            #expect(text(error) != Self.generic, "\(error) has no message of its own")
        }
    }
}
