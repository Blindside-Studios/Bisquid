//
//  MemoryListEditor.swift
//  Relista
//
//  Created by Nicolas Helbig on 28.02.26.
//

import SwiftUI

/// An inline list of texts for a Form section, used by the Wikis page. Squidlets and the
/// default personality use `MemoriesPage` instead.
///
/// The rows belong to the surrounding Form, which does the scrolling. Click or tap one to
/// edit it; swipe or use the context menu to delete it.
///
/// `storageID` namespaces the `@SceneStorage` keys so that multiple
/// instances in the same scene don't trample each other's sheet state.
struct MemoryListEditor: View {
    @Binding var memories: [String]

    /// What the edit sheet is open for: empty when closed, `newMemory` when adding, otherwise
    /// the row ID of the memory being edited. An ID rather than a position, so if the list
    /// changes while the sheet is open (the agent, another device), Save can't land on
    /// whichever memory has moved into that position.
    @SceneStorage private var sheetTarget: String
    @SceneStorage private var draftText: String

    private static let newMemory = "new"

    init(memories: Binding<[String]>, storageID: String) {
        self._memories = memories
        self._sheetTarget = SceneStorage(wrappedValue: "", "memory.\(storageID).sheetTarget")
        self._draftText = SceneStorage(wrappedValue: "", "memory.\(storageID).draftText")
    }

    var body: some View {
        ForEach(rows) { row in
            Button { startEditing(row.id) } label: {
                Text(row.text)
                    .lineLimit(5)
                    // Not `.primary`, which inside a button is a shade of the accent color
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
            }
            #if os(macOS)
            .buttonStyle(.plain)
            #endif
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(row) }
            }
            .contextMenu {
                Button("Edit", systemImage: "pencil") { startEditing(row.id) }
                Button("Delete", systemImage: "trash", role: .destructive) { delete(row) }
            }
            // Each row presents its own sheet. A Form only loads rows near the visible area,
            // so a sheet attached to one fixed row can't open while that row is scrolled away.
            .sheet(isPresented: isSheetPresented(for: row.id)) { editSheet }
        }

        Button { startAdding() } label: {
            Label("Add Entry", systemImage: "plus")
        }
        // Also takes over if the entry being edited disappears, so the typed text isn't lost
        .sheet(isPresented: isSheetPresented(for: isEditingMissingRow ? sheetTarget : Self.newMemory)) { editSheet }
    }

    private var isEditingMissingRow: Bool {
        !sheetTarget.isEmpty && sheetTarget != Self.newMemory && !rows.contains { $0.id == sheetTarget }
    }

    private var rows: [MemoryRow] { MemoryRow.rows(for: memories) }

    private func isSheetPresented(for target: String) -> Binding<Bool> {
        Binding(
            get: { sheetTarget == target },
            set: { if !$0 && sheetTarget == target { sheetTarget = "" } }
        )
    }

    private var editSheet: some View {
        MemoryEditSheet(
            text: $draftText,
            title: sheetTarget == Self.newMemory ? "New Entry" : "Edit Entry",
            onSave: saveDraft
        )
        .interactiveDismissDisabled()
    }

    private func startAdding() {
        draftText = ""
        sheetTarget = Self.newMemory
    }

    private func startEditing(_ rowID: String) {
        guard let row = rows.first(where: { $0.id == rowID }) else { return }
        draftText = row.text
        sheetTarget = row.id
    }

    private func saveDraft() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let target = sheetTarget
        // Close first: the row's ID changes with its text, and the sheet belongs to the row
        sheetTarget = ""
        if target != Self.newMemory,
           let index = rows.first(where: { $0.id == target })?.index {
            memories[index] = trimmed
        } else {
            // Adding, or the memory being edited was changed or removed while the sheet was
            // open. Keep what was typed as a new memory rather than overwrite another one.
            memories.append(trimmed)
        }
    }

    private func delete(_ row: MemoryRow) {
        guard let index = rows.first(where: { $0.id == row.id })?.index else { return }
        memories.remove(at: index)
    }
}

private struct MemoryEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var text: String
    let title: String
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        compatCancelButton { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        compatConfirmButton {
                            onSave()
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 360)
        #endif
    }
}
