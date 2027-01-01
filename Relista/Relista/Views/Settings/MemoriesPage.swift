//
//  MemoriesPage.swift
//  Relista
//
//  Created by Nicolas Helbig on 01.01.27.
//

import SwiftUI

/// Pushes a `MemoriesPage`. The hosting stack decides which list it shows.
struct MemoriesRoute: Hashable {}

/// A page for reading, editing, adding and deleting memories. Must be inside a NavigationStack.
///
/// It only reports edits; whether they apply immediately (quick panel, Personalization) or
/// wait for a Save (Squidlet editor) is up to the owner.
struct MemoriesPage: View {
    /// A closure, so the page itself observes the list and updates when the Squidlet changes it.
    let memories: () -> [String]
    let onChange: (MemoryChange) -> Void

    // The default personality's memories live here, outside of Observation
    @ObservedObject private var settings = SyncedSettings.shared

    private enum EditTarget: Hashable {
        case new
        case memory(String)
    }
    @State private var editTarget: EditTarget?

    var body: some View {
        let rows = MemoryRow.rows(for: memories())
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(rows) { row in
                    MemoryCard(
                        text: row.text,
                        onEdit: { editTarget = .memory(row.text) },
                        onDelete: { onChange(.delete(row.text)) }
                    )
                }
            }
            .padding()
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView("No Memories", systemImage: "brain")
            }
        }
        .compatSoftScrollEdgeEffect(for: .all)
        .navigationTitle("Memories")
        .navigationDestination(item: $editTarget) { target in
            switch target {
            case .new:
                TextEditPage(title: "New Memory", text: "", allowsEmpty: false) { text in
                    onChange(.add(trimmed(text)))
                }
            case .memory(let original):
                TextEditPage(title: "Edit Memory", text: original, allowsEmpty: false) { text in
                    onChange(.replace(old: original, new: trimmed(text)))
                }
            }
        }
        #if os(iOS)
        .background(Color.platformGroupedBackground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Memory", systemImage: "plus") { editTarget = .new }
            }
        }
        #else
        // In the page rather than the toolbar, which a popover doesn't show.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button("Add Memory", systemImage: "plus") { editTarget = .new }
                    .buttonStyle(.borderless)
                Spacer()
            }
            .padding(12)
            .background(.bar)
        }
        #endif
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct MemoryCard: View {
    let text: String
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isExpanded = false
    @State private var isOverflowing = false

    private static let collapsedLines = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .lineLimit(isExpanded ? nil : Self.collapsedLines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .detectsOverflow(of: text, lineLimit: Self.collapsedLines, isOverflowing: $isOverflowing)

            HStack(spacing: 16) {
                if isOverflowing {
                    Button(isExpanded ? "Show Less" : "Show More") { toggle() }
                        .font(.callout)
                }
                Spacer()
                Button(action: onEdit) {
                    Label("Edit", systemImage: "pencil")
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .help("Edit")
                Menu {
                    menuItems
                } label: {
                    Label("More", systemImage: "ellipsis")
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.cardFill)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { toggle() }
        .contextMenu { menuItems }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Edit", systemImage: "pencil", action: onEdit)
        Button("Copy", systemImage: "document.on.document") { copy() }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
    }

    private func toggle() {
        guard isOverflowing else { return }
        withAnimation(.snappy) { isExpanded.toggle() }
    }

    private func copy() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension ShapeStyle where Self == AnyShapeStyle {
    /// Background of a text card on a settings page or in the quick panel.
    static var cardFill: AnyShapeStyle {
        #if os(iOS)
        AnyShapeStyle(Color.platformSecondaryGroupedBackground)
        #else
        AnyShapeStyle(.quaternary.opacity(0.6))
        #endif
    }
}
