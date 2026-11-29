//
//  ChatDraft.swift
//  Relista
//

import SwiftUI

/// Holds the text currently being typed in the prompt field.
///
/// This is a reference type on purpose: views that only pass it along
/// (ContentView, ChatWindow, InputUI) hold the same instance and never read
/// `text` in their bodies, so a keystroke only invalidates the views that
/// actually read it (PromptField / PencilKitInputUI). With a plain
/// `@SceneStorage` String + Bindings, every keystroke re-ran ContentView's
/// body and rebuilt the whole sidebar and message list.
@Observable
final class ChatDraft {
    var text: String = ""
}

/// Mirrors a `ChatDraft` into scene storage so drafts survive scene
/// restoration. Lives in its own tiny view so the per-keystroke SceneStorage
/// write only invalidates this (empty) view, not ContentView.
struct ChatDraftPersister: View {
    let draft: ChatDraft
    @SceneStorage("content.inputMessage") private var persistedText: String = ""
    @State private var hasHydrated = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear {
                guard !hasHydrated else { return }
                hasHydrated = true
                if draft.text.isEmpty { draft.text = persistedText }
            }
            .onChange(of: draft.text) { _, newValue in
                guard hasHydrated else { return }
                persistedText = newValue
            }
    }
}
