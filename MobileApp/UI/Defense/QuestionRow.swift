import SwiftUI

/// One Asked Question in the editor: its text, a remove button, and how the student answered it. Answered / Half / No
/// and the score 1–10 are both always on screen, so a score is one tap; choosing one clears the other. Nothing is
/// selected until the teacher marks it.
///
/// At accessibility sizes the text gets the whole width (Remove goes under it), Answered / Half / No become three
/// labelled buttons instead of a strip of small icons, and the score cells wrap at a capped size.
struct QuestionRow: View {
    @Binding var question: DraftQuestion
    /// Points out an unmarked question once the teacher has tried to save.
    let flagsUnmarked: Bool
    /// Removes the question; nil (a read-only Defense) draws no remove button.
    let remove: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var removeSide: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize.isAccessibilitySize {
                Text(question.text)
                if let remove {
                    Button(role: .destructive, action: remove) {
                        Label("Remove", systemImage: "minus.circle.fill")
                            .foregroundStyle(.red)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove Question")
                }
                ResultButtons(choice: choice)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(question.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let remove {
                        Button(action: remove) {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.red)
                                .imageScale(.large)
                                .frame(minWidth: removeSide, minHeight: removeSide)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove Question")
                    }
                }
                Picker("Result", selection: choice) {
                    Text("Answered").tag(AnswerChoice?.some(.answered))
                    Text("Half").tag(AnswerChoice?.some(.half))
                    Text("No").tag(AnswerChoice?.some(.notAnswered))
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ScoreChips(score: score)
            if flagsUnmarked, question.result == nil {
                Label("Not marked", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    private var choice: Binding<AnswerChoice?> {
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

/// How an Asked Question was answered, short of a score.
enum AnswerChoice: Hashable, CaseIterable {
    case answered, half, notAnswered

    var title: LocalizedStringResource {
        switch self {
        case .answered: "Answered"
        case .half: "Half"
        case .notAnswered: "No"
        }
    }

    var accessibilityTitle: LocalizedStringResource {
        self == .notAnswered ? "Not answered" : title
    }

    var symbol: String {
        switch self {
        case .answered: "checkmark.circle"
        case .half: "circle.lefthalf.filled"
        case .notAnswered: "xmark.circle"
        }
    }
}

/// Answered / Half / No at accessibility sizes: three bordered buttons with an icon and the word, side by side when the
/// words fit, one under another when they do not. Each is at least 44 pt high and says what it is to VoiceOver.
private struct ResultButtons: View {
    @Binding var choice: AnswerChoice?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(AnswerChoice.allCases, id: \.self) { option in
                    button(option) {
                        VStack(spacing: 2) {
                            Image(systemName: option.symbol)
                            Text(option.title).fixedSize()
                        }
                    }
                }
            }
            VStack(spacing: 8) {
                ForEach(AnswerChoice.allCases, id: \.self) { option in
                    button(option) {
                        HStack(spacing: 8) {
                            Image(systemName: option.symbol)
                                .imageScale(.small)
                            // The whole word, smaller if need be: "Answer…" would not say which button it is.
                            Text(option.title)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                    }
                }
            }
        }
    }

    private func button(_ option: AnswerChoice, @ViewBuilder label: () -> some View) -> some View {
        Button { choice = option } label: {
            label()
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .chip(isChosen: choice == option, shape: .roundedRectangle)
        .accessibilityLabel(Text(option.accessibilityTitle))
        .accessibilityAddTraits(choice == option ? .isSelected : [])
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
