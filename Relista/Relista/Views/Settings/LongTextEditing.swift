//
//  LongTextEditing.swift
//  Relista
//
//  Created by Nicolas Helbig on 01.01.27.
//
//  Shared pieces for reading and editing long texts: instructions and memories.
//

import SwiftUI

// MARK: - Truncation

extension View {
    /// Reports whether `text` needs more than `lineLimit` lines at this view's width.
    /// Uses the font of the surrounding environment, so apply it inside any `.font(...)`.
    func detectsOverflow(of text: String, lineLimit: Int, isOverflowing: Binding<Bool>) -> some View {
        modifier(OverflowDetector(text: text, lineLimit: lineLimit, isOverflowing: isOverflowing))
    }
}

private struct OverflowDetector: ViewModifier {
    let text: String
    let lineLimit: Int
    @Binding var isOverflowing: Bool

    @State private var limitedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(alignment: .top) {
                // Laid out at the content's width but never drawn.
                ZStack(alignment: .top) {
                    Text(text)
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { limitedHeight = $0 }
                    Text(text)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
                .hidden()
                .accessibilityHidden(true)
            }
            .onChange(of: fullHeight > limitedHeight + 1, initial: true) { _, newValue in
                isOverflowing = newValue
            }
    }
}

// MARK: - Capped prompt field

/// The system prompt inside a form: grows to a few lines, then scrolls.
struct CappedPromptField: View {
    @Binding var text: String
    let placeholder: String
    @Binding var isOverflowing: Bool

    static let maxLines = 8

    var body: some View {
        #if os(macOS)
        // A TextEditor rather than a vertical TextField, where Return submits instead of
        // adding a line.
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 80, maxHeight: 132)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.placeholder)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .detectsOverflow(of: text, lineLimit: Self.maxLines, isOverflowing: $isOverflowing)
        #else
        TextField("System Prompt", text: $text, prompt: Text(placeholder), axis: .vertical)
            .lineLimit(5...Self.maxLines)
            .labelsHidden()
            .detectsOverflow(of: text, lineLimit: Self.maxLines, isOverflowing: $isOverflowing)
        #endif
    }
}

// MARK: - Full-page editor

/// A pushed page for editing one long text. Nothing is written until Done; while there are
/// unsaved edits, Cancel replaces the back button so leaving is always a clear choice.
struct TextEditPage: View {
    let title: String
    let original: String
    var allowsEmpty = true
    let onSave: (String) -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.openInTextWindow) private var openInTextWindow
    #endif

    init(title: String, text: String, allowsEmpty: Bool = true, onSave: @escaping (String) -> Void) {
        self.title = title
        self.original = text
        self.allowsEmpty = allowsEmpty
        self.onSave = onSave
        _text = State(initialValue: text)
    }

    private var isModified: Bool { text != original }

    private var canSave: Bool {
        isModified && (allowsEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .focused($isFocused)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 12)
            .onAppear { if original.isEmpty { isFocused = true } }
            .navigationTitle(title)
            .navigationBarBackButtonHidden(isModified)
            .interactiveDismissDisabled(isModified)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isModified {
                    ToolbarItem(placement: .cancellationAction) {
                        compatCancelButton { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    compatConfirmButton { save() }
                        .disabled(!canSave)
                }
            }
            #else
            // In the page rather than the toolbar, which a popover doesn't show.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TextEditBar(
                    onCancel: isModified ? { dismiss() } : nil,
                    onDone: save,
                    canSave: canSave
                ) {
                    if let openInTextWindow {
                        Button("Open in Window", systemImage: "macwindow") {
                            openInTextWindow(TextWindowSession(title: title, text: text, original: original, allowsEmpty: allowsEmpty, onSave: onSave))
                        }
                        .labelStyle(.iconOnly)
                        .help("Open in Window")
                    }
                }
            }
            #endif
    }

    private func save() {
        onSave(text)
        dismiss()
    }
}

#if os(macOS)
private struct TextEditBar<Leading: View>: View {
    let onCancel: (() -> Void)?
    let onDone: () -> Void
    let canSave: Bool
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack {
            leading
            Spacer()
            if let onCancel {
                Button("Cancel", role: .cancel, action: onCancel)
            }
            // Command-Return, because Return adds a line
            Button("Done", action: onDone)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSave)
        }
        .padding(12)
        .background(.bar)
    }
}

// MARK: - Text window

/// What a text window is editing. Kept in memory only: the window has no meaning without the
/// view that opened it, so it isn't restored after a relaunch.
@Observable
final class TextWindowSession: Identifiable {
    let id: UUID
    let title: String
    @ObservationIgnored fileprivate let original: String
    @ObservationIgnored fileprivate let allowsEmpty: Bool
    /// Nil when the window edits someone else's draft directly, which does its own saving.
    @ObservationIgnored fileprivate let onSave: ((String) -> Void)?
    @ObservationIgnored private let linkedText: Binding<String>?
    private var ownText: String

    /// A window that holds its own text and hands it over on Done.
    init(title: String, text: String, original: String, allowsEmpty: Bool, onSave: @escaping (String) -> Void) {
        self.id = UUID()
        self.title = title
        self.original = original
        self.allowsEmpty = allowsEmpty
        self.onSave = onSave
        self.linkedText = nil
        self.ownText = text
    }

    /// A larger view of text that lives in an open editor. `text` must read from an
    /// observable object, or the window won't notice edits made in the editor.
    init(id: UUID, title: String, editing text: Binding<String>) {
        self.id = id
        self.title = title
        self.original = ""
        self.allowsEmpty = true
        self.onSave = nil
        self.linkedText = text
        self.ownText = ""
    }

    var text: String {
        get { linkedText?.wrappedValue ?? ownText }
        set {
            if let linkedText { linkedText.wrappedValue = newValue } else { ownText = newValue }
        }
    }

    fileprivate var hasUnsavedText: Bool { onSave != nil && text != original }

    fileprivate var canFinish: Bool {
        guard onSave != nil else { return true }
        return hasUnsavedText && (allowsEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

@Observable
final class TextWindowSessions {
    static let shared = TextWindowSessions()
    static let windowID = "textEditor"

    private(set) var sessions: [UUID: TextWindowSession] = [:]

    func begin(_ session: TextWindowSession) { sessions[session.id] = session }

    /// Also closes the session's window, if it is still open.
    func end(_ id: UUID) { sessions[id] = nil }
}

struct TextWindowContent: View {
    let sessionID: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let sessionID, let session = TextWindowSessions.shared.sessions[sessionID] {
            @Bindable var session = session
            TextEditor(text: $session.text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(12)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    TextEditBar(
                        onCancel: session.hasUnsavedText ? { TextWindowSessions.shared.end(sessionID) } : nil,
                        onDone: {
                            session.onSave?(session.text)
                            TextWindowSessions.shared.end(sessionID)
                        },
                        canSave: session.canFinish
                    ) { }
                }
                .navigationTitle(session.title)
                // Cancel and Done are the only ways out while there is something to lose
                .windowDismissBehavior(session.hasUnsavedText ? .disabled : .automatic)
                .onDisappear { TextWindowSessions.shared.end(sessionID) }
        } else {
            Color.clear
                .windowDismissBehavior(.automatic)
                .task {
                    // Let the window take in that it may close again. Right after Done or
                    // Cancel it is still blocked by the unsaved text and ignores the call.
                    try? await Task.sleep(for: .milliseconds(50))
                    dismiss()
                }
        }
    }
}

private struct OpenInTextWindowKey: EnvironmentKey {
    static let defaultValue: ((TextWindowSession) -> Void)? = nil
}

extension EnvironmentValues {
    /// Set by containers that can hand an edit over to a separate window.
    var openInTextWindow: ((TextWindowSession) -> Void)? {
        get { self[OpenInTextWindowKey.self] }
        set { self[OpenInTextWindowKey.self] = newValue }
    }
}
#endif
