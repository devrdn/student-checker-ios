import SwiftUI

// The look-and-feel adapter: the only file that knows about Liquid Glass. Each modifier has a glass branch for
// iOS 26 and later and a classic branch for iOS 18–25, so the screens stay single-path.
//
// Rules (design doc, Anti-goals): glass only on controls floating over content, never on rows, cards or lists;
// nothing glass sits on glass; text on glass stays `.primary`; at most one prominent control per screen; system bars,
// toolbars and sheets keep their own background.

extension View {
    /// A custom control floating over content, such as the + Question bar.
    @ViewBuilder
    func floatingBar() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: .capsule)
        } else {
            background(.bar, in: .capsule)
                .overlay { Capsule().strokeBorder(.separator, lineWidth: 0.5) }
        }
    }
}

extension View {
    /// A short message floating over content, such as the sign-in confirmation. Not interactive.
    @ViewBuilder
    func floatingNotice() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.bar, in: .capsule)
                .overlay { Capsule().strokeBorder(.separator, lineWidth: 0.5) }
        }
    }
}

/// Floating controls side by side, such as the + Question bar of the Defense editor. On glass
/// they share one container, so neighbours blend and morph together instead of sampling each other.
struct FloatingControls<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) { content }
            }
        } else {
            HStack(spacing: 12) { content }
        }
    }
}

/// The toolbar button that confirms a sheet, such as Save in the Defense editor. On glass it takes the confirm role,
/// which the toolbar draws as its one prominent (tinted) control; below iOS 26 it is a plain toolbar button.
struct ConfirmButton<Label: View>: View {
    private let action: () -> Void
    private let label: Label

    init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(role: .confirm, action: action) { label }
        } else {
            Button(action: action) { label }
        }
    }
}

/// The toolbar button that closes a sheet without saving. On iOS 26 and later it takes the close role, which the
/// toolbar draws as the system's glass xmark; below, a plain "Cancel" button.
struct CloseButton: View {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(role: .close, action: action)
                .accessibilityLabel("Cancel")
        } else {
            Button("Cancel", action: action)
                .accessibilityLabel("Cancel")
        }
    }
}
