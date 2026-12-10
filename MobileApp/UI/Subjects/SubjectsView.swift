import SwiftUI

/// The root screen: the teacher's Subjects.
struct SubjectsView: View {
    let model: AppModel
    let session: TeacherSession
    @State private var isAddingSubject = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if session.subjects.isEmpty {
                ContentUnavailableView {
                    Label("Add your first Subject", systemImage: "books.vertical")
                } description: {
                    Text("A Subject is a course you teach, such as Web development.")
                } actions: {
                    Button("Add Subject") { isAddingSubject = true }
                        .buttonStyle(.bordered)
                }
            } else {
                List(session.subjects) { subject in
                    NavigationLink(value: Route.subject(subject.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(subject.name)
                            if let status = status(of: subject) {
                                Text(status)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("subjectRow")
                }
            }
        }
        .navigationTitle("Subjects")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                AccountMenu(model: model)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAddingSubject = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Subject")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let email = model.signInNotice {
                SignInNotice(email: email)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .task(id: email) {
                        try? await Task.sleep(for: .seconds(3))
                        guard !Task.isCancelled else { return }
                        model.clearSignInNotice()
                    }
            }
        }
        .animation(.default, value: model.signInNotice)
        .sheet(isPresented: $isAddingSubject) {
            AddSubjectSheet(session: session)
        }
    }

    private func status(of subject: Subject) -> LocalizedStringResource? {
        guard subject.connection != nil else { return "Not connected" }
        switch session.pendingChangeCount(subjectID: subject.id) {
        case 0: return nil
        case 1: return "1 change not synced"
        case let count: return "\(count) changes not synced"
        }
    }
}

/// "Signed in as <email>", floating at the bottom of Subjects until the screen clears it.
private struct SignInNotice: View {
    let email: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Signed in as \(email)")
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.5)
        }
        .font(.subheadline)
        .padding(.horizontal, typeSize.isAccessibilitySize ? 28 : 16)
        .padding(.vertical, typeSize.isAccessibilitySize ? 16 : 10)
        .floatingNotice()
        .accessibilityElement(children: .combine)
        .onAppear {
            AccessibilityNotification.Announcement("Signed in as \(email)").post()
        }
    }
}
