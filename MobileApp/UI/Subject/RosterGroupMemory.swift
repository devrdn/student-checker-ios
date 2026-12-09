import Foundation

extension GroupChoice {
    /// The name the Group menu shows: the Group, or its Subgroup. A Subgroup named after its Group ("21-1/1") reads on
    /// its own; another ("1") follows the Group's name ("ИП-21 / 1"). A blank Group is "No Group".
    var label: String {
        guard let subgroup else { return group.isEmpty ? String(localized: "No Group") : group }
        return subgroup.hasPrefix(group) ? subgroup : "\(group) / \(subgroup)"
    }
}

/// The Group the roster showed last, per Subject, on this phone only (not synced).
struct RosterGroupMemory {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The remembered choice if it is still among `choices`; otherwise the first of them, or nil when there is none.
    func choice(subjectID: UUID, among choices: [GroupChoice]) -> GroupChoice? {
        if let data = defaults.data(forKey: Self.key(subjectID)),
           let remembered = try? JSONDecoder().decode(GroupChoice.self, from: data),
           choices.contains(remembered) {
            return remembered
        }
        return choices.first
    }

    func remember(_ choice: GroupChoice, subjectID: UUID) {
        guard let data = try? JSONEncoder().encode(choice) else { return }
        defaults.set(data, forKey: Self.key(subjectID))
    }

    private static func key(_ subjectID: UUID) -> String {
        "roster.group.\(subjectID.uuidString)"
    }
}
