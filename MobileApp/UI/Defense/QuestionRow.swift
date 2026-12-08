import SwiftUI

/// One Asked Question in the editor: its text and how the student answered it. Nothing is selected until the teacher
/// marks it; "1–10" then asks for the score.
struct QuestionRow: View {
    @Binding var question: DraftQuestion
    /// Points out an unmarked question once the teacher has tried to save.
    let flagsUnmarked: Bool
    /// "1–10" is chosen but no score is picked yet; the question stays unmarked meanwhile.
    @State private var wantsScore = false

    private enum Choice: Hashable {
        case answered, half, notAnswered, score
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(question.text)
            Picker("Result", selection: choice) {
                Text("Answered").tag(Choice?.some(.answered))
                Text("Half").tag(Choice?.some(.half))
                Text("No").tag(Choice?.some(.notAnswered))
                Text("1–10").tag(Choice?.some(.score))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if choice.wrappedValue == .score {
                HStack {
                    Text("Score")
                    Spacer()
                    Picker("Score", selection: score) {
                        Text("Choose").tag(Int?.none)
                        ForEach(1...10, id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
            }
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
            case .score: .score
            case nil: wantsScore ? .score : nil
            }
        } set: { choice in
            wantsScore = choice == .score
            switch choice {
            case .answered: question.result = .answered
            case .half: question.result = .half
            case .notAnswered: question.result = .notAnswered
            case .score: if case .score = question.result {} else { question.result = nil }
            case nil: question.result = nil
            }
        }
    }

    private var score: Binding<Int?> {
        Binding {
            if case .score(let value) = question.result { value } else { nil }
        } set: { value in
            wantsScore = true
            question.result = value.map(AnswerResult.score)
        }
    }
}

#Preview {
    @Previewable @State var marked = DraftQuestion(source: .typed("Why?"), text: "Why?", result: .score(7))
    @Previewable @State var unmarked = DraftQuestion(source: .typed("What does a PHP session store?"), text: "What does a PHP session store?")
    Form {
        QuestionRow(question: $marked, flagsUnmarked: true)
        QuestionRow(question: $unmarked, flagsUnmarked: true)
    }
}
