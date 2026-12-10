import Foundation

/// A Group of the Subject, or one Subgroup of it: whose Students the roster lists.
nonisolated struct GroupChoice: Hashable, Codable, Sendable {
    let group: String
    /// nil: the whole Group, every Subgroup included.
    let subgroup: String?

    func contains(_ student: Student) -> Bool {
        student.group == group && (subgroup == nil || student.subgroup == subgroup)
    }
}

/// A Student's state on one Work, as the roster shows it.
struct WorkMark: Identifiable, Equatable {
    let work: Work
    /// What the Group sheet cell shows: the latest Defense's Grade, `answered/asked` or score; nil with no Defense.
    let value: String?
    /// The latest Defense has a Grade, so `value` is that Grade.
    let isGrade: Bool
    let attempts: Int
    var id: UUID { work.id }
}

struct RosterRow: Identifiable, Equatable {
    let student: Student
    /// One per Work of `rosterWorks(subjectID:)`, in its order.
    let marks: [WorkMark]
    /// Changes about the Student are waiting to reach the spreadsheet (`pendingStudentIDs(subjectID:)`).
    let hasPendingChanges: Bool
    var id: UUID { student.id }
}

/// A Student's Defenses of one Work, oldest first.
struct WorkDefenses: Identifiable, Equatable {
    let workID: UUID
    /// nil when the Work was removed from the spreadsheet.
    let work: Work?
    let defenses: [DefenseRecord]
    var id: UUID { workID }
}

/// What the Subject screen (the Group roster) and the Student screen show.
extension TeacherSession {
    /// Each Group of `groups(subjectID:)`, then its Subgroups.
    func groupChoices(subjectID: UUID) -> [GroupChoice] {
        groups(subjectID: subjectID).flatMap { group in
            [GroupChoice(group: group, subgroup: nil)]
                + subgroups(subjectID: subjectID, group: group).map { GroupChoice(group: group, subgroup: $0) }
        }
    }

    /// The Works in the Group sheets' column order: Labs in Works-sheet order, then the Individual Work.
    func rosterWorks(subjectID: UUID) -> [Work] {
        let works = works(subjectID: subjectID)
        return works.filter { $0.kind == .lab } + works.filter { $0.kind == .individual }
    }

    /// With a blank query, the chosen Group's or Subgroup's Students by surname (everyone when `choice` is nil);
    /// otherwise the Subject's Students matching the query, the chosen ones first (`searchStudents`). Each row has a
    /// mark per Work of `rosterWorks(subjectID:)`.
    func roster(subjectID: UUID, choice: GroupChoice?, query: String) -> [RosterRow] {
        guard let state = try? subjectState(subjectID) else { return [] }
        let students = query.allSatisfy(\.isWhitespace)
            ? self.students(subjectID: subjectID).filter { choice?.contains($0) ?? true }
            : searchStudents(subjectID: subjectID, query: query, group: choice?.group, subgroup: choice?.subgroup)

        // One pass over the Defenses: each Student's latest Defense of each Work, the last in
        // `DefenseRules.orderedByRecording` (a tie goes to the one saved later), and how many there are.
        var latest: [StudentWork: (latest: Defense, count: Int)] = [:]
        for defense in state.defenses {
            let key = StudentWork(studentID: defense.studentID, workID: defense.workID)
            if let entry = latest[key] {
                latest[key] = (defense.recordedAt >= entry.latest.recordedAt ? defense : entry.latest, entry.count + 1)
            } else {
                latest[key] = (defense, 1)
            }
        }

        let works = rosterWorks(subjectID: subjectID)
        let pending = pendingStudentIDs(subjectID: subjectID)
        return students.map { student in
            let marks = works.map { work in
                let entry = latest[StudentWork(studentID: student.id, workID: work.id)]
                return WorkMark(work: work, value: entry.map { summaryText(of: $0.latest) }, isGrade: entry?.latest.grade != nil,
                                attempts: entry?.count ?? 0)
            }
            return RosterRow(student: student, marks: marks, hasPendingChanges: pending.contains(student.id))
        }
    }

    /// The Students that changes waiting to reach the spreadsheet are about: their Students row (written or
    /// removed), a Group sheet cell of theirs, or the Journal row of one of their Defenses. A Student whose removal waits
    /// is no longer listed, so it never stops `removeStudent` itself.
    func pendingStudentIDs(subjectID: UUID) -> Set<UUID> {
        guard let state = try? subjectState(subjectID) else { return [] }
        var students = Set<UUID>()
        var journalRows = Set<UUID>()
        for operation in state.outbox {
            switch operation {
            case .upsertStudent(let id), .deleteStudent(let id), .refreshSummaryCell(studentID: let id, workID: _):
                students.insert(id)
            case .upsertJournal(let defenseID):
                journalRows.insert(defenseID)
            case .upsertWork, .upsertQuestion, .deleteQuestion, .deleteJournal:
                break
            }
        }
        if !journalRows.isEmpty {
            for defense in state.defenses where journalRows.contains(defense.id) {
                students.insert(defense.studentID)
            }
        }
        return students
    }

    /// The Student's Defenses by Work, each oldest first with its attempt number: one entry per Work of
    /// `rosterWorks(subjectID:)`, empty when the Student has none of it, then one per Work removed from the
    /// spreadsheet that still has Defenses of the Student, in the order of their first Defense.
    func studentDefenses(subjectID: UUID, studentID: UUID) -> [WorkDefenses] {
        guard let state = try? subjectState(subjectID) else { return [] }
        let (student, isListed) = state.defenseStudent(studentID)
        var byWork: [UUID: [DefenseRecord]] = [:]
        var workOrder: [UUID] = []
        for defense in DefenseRules.orderedByRecording(state.defenses.filter { $0.studentID == studentID }) {
            let attempt = (byWork[defense.workID]?.count ?? 0) + 1
            if attempt == 1 { workOrder.append(defense.workID) }
            byWork[defense.workID, default: []].append(record(of: defense, student: student, isStudentListed: isListed, attempt: attempt))
        }
        let works = rosterWorks(subjectID: subjectID)
        let listed = Set(works.map(\.id))
        return works.map { WorkDefenses(workID: $0.id, work: $0, defenses: byWork[$0.id] ?? []) }
            + workOrder.filter { !listed.contains($0) }.map { WorkDefenses(workID: $0, work: nil, defenses: byWork[$0] ?? []) }
    }

    /// The Students no longer listed whose Defenses the phone still holds, by surname, as the phone kept them. One
    /// removed before version 2 was not kept: their `fullName` and `group` are empty.
    func removedStudents(subjectID: UUID) -> [Student] {
        guard let state = try? subjectState(subjectID) else { return [] }
        let listed = Set(state.students.map(\.id))
        let kept = Dictionary(state.removedStudents.map { ($0.id, $0) }) { first, _ in first }
        var seen = Set<UUID>()
        var removed: [Student] = []
        for defense in state.defenses where !listed.contains(defense.studentID) && seen.insert(defense.studentID).inserted {
            removed.append(kept[defense.studentID] ?? Student(id: defense.studentID, fullName: "", group: "", subgroup: nil))
        }
        return removed.sortedBySurname()
    }
}

/// A Student's Defenses of one Work, as a key.
struct StudentWork: Hashable {
    let studentID: UUID
    let workID: UUID

    /// `defenses` by Student and Work, each list in the order of `defenses`.
    static func index(_ defenses: [Defense]) -> [StudentWork: [Defense]] {
        Dictionary(grouping: defenses) { StudentWork(studentID: $0.studentID, workID: $0.workID) }
    }
}

/// `StudentWork.index` of the Defenses last asked for, made again only when they differ: a push lays out the Group
/// sheets and writes their cells from one index while no Defense changed in between.
struct StudentWorkIndex {
    private var indexed: [Defense] = []
    private var index: [StudentWork: [Defense]] = [:]

    /// `StudentWork.index(defenses)`. Unchanged Defenses share their storage with the indexed ones, so telling them
    /// apart costs nothing.
    mutating func defenses(_ defenses: [Defense]) -> [StudentWork: [Defense]] {
        if defenses != indexed {
            indexed = defenses
            index = StudentWork.index(defenses)
        }
        return index
    }
}
