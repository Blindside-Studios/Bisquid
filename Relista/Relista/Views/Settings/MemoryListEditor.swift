//
//  MemoryListEditor.swift
//  Relista
//
//  Created by Nicolas Helbig on 28.02.26.
//

import SwiftUI

/// A reusable list editor for an array of memory strings.
/// Designed to be used inside a Form Section.
///
/// Each platform gets its own idiom: on macOS a selectable table with a +/− bar, as in
/// System Settings; on iOS Settings-style rows (tap to edit, swipe to delete) with an add row.
///
/// `storageID` namespaces the `@SceneStorage` keys so that multiple
/// instances in the same scene (e.g. Personalization + Agent editor) don't
/// trample each other's sheet state.
struct MemoryListEditor: View {
    @Binding var memories: [String]

    /// What the edit sheet is open for: empty when closed, `newMemory` when adding, otherwise
    /// the row ID of the memory being edited. An ID rather than a position, so if the list
    /// changes while the sheet is open (the agent, another device), Save can't land on
    /// whichever memory has moved into that position.
    @SceneStorage private var sheetTarget: String
    @SceneStorage private var draftText: String

    #if os(macOS)
    @State private var selection: Set<String> = []
    #endif

    private static let newMemory = "new"

    init(memories: Binding<[String]>, storageID: String) {
        self._memories = memories
        self._sheetTarget = SceneStorage(wrappedValue: "", "memory.\(storageID).sheetTarget")
        self._draftText = SceneStorage(wrappedValue: "", "memory.\(storageID).draftText")
    }

    var body: some View {
        #if os(macOS)
        macOSList
        #else
        iOSList
        #endif
    }

    // MARK: - macOS

    #if os(macOS)
    private var macOSList: some View {
        List(selection: $selection) {
            ForEach(rows) { row in
                Text(row.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(row.text)
                    .tag(row.id)
            }
        }
        .listStyle(.bordered)
        .alternatingRowBackgrounds()
        .contextMenu(forSelectionType: String.self) { ids in
            Button("Edit…") { if let id = ids.first { startEditing(id) } }
                .disabled(ids.count != 1)
            Button("Delete", role: .destructive) { delete(ids) }
        } primaryAction: { ids in
            // Double-click or Return
            if ids.count == 1, let id = ids.first { startEditing(id) }
        }
        .onDeleteCommand { delete(selection) }
        .overlay {
            if memories.isEmpty {
                Text("No Memories")
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) {
                barButton("plus", help: "Add Memory") { startAdding() }
                Divider().frame(height: 14)
                barButton("minus", help: "Delete Selected") { delete(selection) }
                    .disabled(selection.isEmpty)
                Spacer()
            }
            .padding(.horizontal, 2)
            .background(.background)
            .overlay(alignment: .top) { Divider() }
        }
        // A List has no height of its own inside a Form row; size to the row count
        // within a range and scroll past it.
        .frame(height: CGFloat(min(max(memories.count, 3), 8)) * 26 + 26)
        .sheet(isPresented: isSheetPresented) { editSheet }
    }

    private func barButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
    #endif

    // MARK: - iOS

    #if !os(macOS)
    @ViewBuilder
    private var iOSList: some View {
        ForEach(rows) { row in
            Button { startEditing(row.id) } label: {
                Text(row.text)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { delete([row.id]) }
            }
            .contextMenu {
                Button("Edit", systemImage: "pencil") { startEditing(row.id) }
                Button("Delete", systemImage: "trash", role: .destructive) { delete([row.id]) }
            }
        }

        Button { startAdding() } label: {
            Label("Add Memory", systemImage: "plus")
        }
        // On the add row rather than the ForEach, which would attach one sheet per row.
        .sheet(isPresented: isSheetPresented) { editSheet }
    }
    #endif

    // MARK: - Shared

    /// A memory with a row ID unique within the list. The ID is the memory's content hash
    /// (the same one the memory tool uses), with a counter for exact duplicates, which
    /// would otherwise share one.
    private struct Row: Identifiable {
        let id: String
        let index: Int
        let text: String
    }

    private var rows: [Row] {
        var seen: [String: Int] = [:]
        return memories.enumerated().map { index, text in
            let hash = SyncedSettings.memoryID(for: text)
            let n = seen[hash, default: 0]
            seen[hash] = n + 1
            return Row(id: n == 0 ? hash : "\(hash)-\(n)", index: index, text: text)
        }
    }

    private var isSheetPresented: Binding<Bool> {
        Binding(
            get: { !sheetTarget.isEmpty },
            set: { if !$0 { sheetTarget = "" } }
        )
    }

    private var editSheet: some View {
        MemoryEditSheet(
            text: $draftText,
            title: sheetTarget == Self.newMemory ? "New Memory" : "Edit Memory",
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
        if sheetTarget != Self.newMemory,
           let index = rows.first(where: { $0.id == sheetTarget })?.index {
            memories[index] = trimmed
        } else {
            // Adding, or the memory being edited was changed or removed while the sheet was
            // open. Keep what was typed as a new memory rather than overwrite another one.
            memories.append(trimmed)
        }
    }

    private func delete(_ rowIDs: Set<String>) {
        let offsets = IndexSet(rows.filter { rowIDs.contains($0.id) }.map(\.index))
        guard !offsets.isEmpty else { return }
        memories.remove(atOffsets: offsets)
        #if os(macOS)
        selection.subtract(rowIDs)
        #endif
    }
}

private struct MemoryEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var text: String
    let title: String
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 100)
                }
            }
            .compatSoftScrollEdgeEffect(for: .all)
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
        .frame(minWidth: 420, minHeight: 220)
        #endif
    }
}
