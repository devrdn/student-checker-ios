import SwiftUI

/// One Asked Question in the editor: its text, a remove button, and how the student answered it. Answered / Half / No
/// and the score chips 1–10 are both always on screen, so a score is one tap; choosing one clears the other. Nothing
/// is selected until the teacher marks it.
struct QuestionRow: View {
    @Binding var question: DraftQuestion
    /// Points out an unmarked question once the teacher has tried to save.
    let flagsUnmarked: Bool
    /// Removes the question; nil (a read-only Defense) draws no remove button.
    let remove: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Choice: Hashable {
        case answered, half, notAnswered
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(question.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let remove {
                    Button(action: remove) {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                            .imageScale(.large)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove Question")
                }
            }
            Picker("Result", selection: choice) {
                if typeSize.isAccessibilitySize {
                    Image(systemName: "checkmark.circle").accessibilityLabel("Answered").tag(Choice?.some(.answered))
                    Image(systemName: "circle.lefthalf.filled").accessibilityLabel("Half").tag(Choice?.some(.half))
                    Image(systemName: "xmark.circle").accessibilityLabel("Not answered").tag(Choice?.some(.notAnswered))
                } else {
                    Text("Answered").tag(Choice?.some(.answered))
                    Text("Half").tag(Choice?.some(.half))
                    Text("No").tag(Choice?.some(.notAnswered))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ScoreChips(score: score)
            if flagsUnmarked, question.result == nil {
                Label("Not marked", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private var choice: Binding<Choice?> {
        Binding {
            switch question.result {
            case .answered: .answered
            case .half: .half
            case .notAnswered: .notAnswered
            case .score, nil: nil
            }
        } set: { choice in
            switch choice {
            case .answered: question.result = .answered
            case .half: question.result = .half
            case .notAnswered: question.result = .notAnswered
            case nil: question.result = nil
            }
        }
    }

    private var score: Binding<Int?> {
        Binding {
            if case .score(let value) = question.result { value } else { nil }
        } set: { value in
            question.result = value.map(AnswerResult.score)
        }
    }
}

#Preview {
    @Previewable @State var marked = DraftQuestion(source: .typed("Why?"), text: "Why?", result: .score(7))
    @Previewable @State var unmarked = DraftQuestion(source: .typed("What does a PHP session store?"), text: "What does a PHP session store?")
    Form {
        QuestionRow(question: $marked, flagsUnmarked: true) {}
        QuestionRow(question: $unmarked, flagsUnmarked: true) {}
    }
}
