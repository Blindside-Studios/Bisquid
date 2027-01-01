//
//  QuickSettingsButton.swift
//  Relista
//
//  Created by Nicolas Helbig on 01.01.27.
//

import SwiftUI

/// Opens the instructions and memories behind the current chat: the active Squidlet's, or
/// the default personality's when there is none.
struct QuickSettingsButton: View {
    let agentID: UUID?

    #if os(macOS)
    @State private var showPopover = false
    @Environment(\.openWindow) private var openWindow
    #else
    // Shared by key with ContentView, which presents the actual sheet — see the
    // comment there for why the presentation itself doesn't happen in this view.
    @SceneStorage("chat.showingQuickSettings") private var showingQuickSettings: Bool = false
    #endif

    var body: some View {
        Button {
            #if os(macOS)
            showPopover.toggle()
            #else
            showingQuickSettings = true
            #endif
        } label: {
            Label("Instructions and Memories", systemImage: "person.text.rectangle")
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .help("Instructions and Memories")
        #if os(iOS)
        .hoverEffect(.highlight)
        #else
        .popover(isPresented: $showPopover) {
            QuickSettingsPanel(agentID: agentID)
                .frame(width: 380, height: 480)
                .environment(\.openInTextWindow) { session in
                    // Close the popover first, so the window never depends on it
                    showPopover = false
                    TextWindowSessions.shared.begin(session)
                    openWindow(id: TextWindowSessions.windowID, value: session.id)
                }
        }
        #endif
    }
}

/// A compact overview of one personality. Edits made from here apply on Done, immediately.
struct QuickSettingsPanel: View {
    /// Nil for the default personality.
    let agentID: UUID?

    // The default personality's texts live here, outside of Observation
    @ObservedObject private var settings = SyncedSettings.shared
    @Environment(\.dismiss) private var dismiss

    private struct PromptRoute: Hashable {}

    private static let previewedMemories = 3

    private var agent: Agent? { agentID.flatMap { AgentManager.getAgent(fromUUID: $0) } }

    var body: some View {
        NavigationStack {
            Group {
                if agentID != nil && agent == nil {
                    ContentUnavailableView(
                        "Squidlet Not Found",
                        systemImage: "questionmark.circle",
                        description: Text("This Squidlet may have been deleted.")
                    )
                } else {
                    overview
                }
            }
            .navigationDestination(for: PromptRoute.self) { _ in
                TextEditPage(title: "Instructions", text: SyncedSettings.systemPrompt(for: agentID)) {
                    SyncedSettings.setSystemPrompt($0, for: agentID)
                }
            }
            .navigationDestination(for: MemoriesRoute.self) { _ in
                MemoriesPage(memories: { SyncedSettings.memories(for: agentID) }) {
                    SyncedSettings.changeMemories(for: agentID, $0)
                }
            }
            #if os(iOS)
            .background(Color.platformGroupedBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            #endif
        }
    }

    private var overview: some View {
        let prompt = SyncedSettings.systemPrompt(for: agentID)
        let memories = SyncedSettings.memories(for: agentID)

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    AgentManager.getAgentImage(fromUUID: agentID)
                        .frame(width: 36, height: 36)
                    Text(agent?.name ?? "Default")
                        .font(.title2.bold())
                        .lineLimit(1)
                }

                section("Instructions", route: PromptRoute()) {
                    if prompt.isEmpty {
                        Text("No instructions yet").foregroundStyle(.secondary)
                    } else {
                        Text(prompt).lineLimit(6)
                    }
                }

                section("Memories", count: memories.count, route: MemoriesRoute()) {
                    if memories.isEmpty {
                        Text("No memories yet").foregroundStyle(.secondary)
                    } else {
                        // The latest ones, newest first
                        let preview = MemoryRow.rows(for: memories).suffix(Self.previewedMemories).reversed()
                        ForEach(Array(preview)) { row in
                            if row.id != preview.first?.id { Divider() }
                            Text(row.text).lineLimit(2)
                        }
                    }
                }
            }
            .padding()
        }
    }

    /// A titled card that previews its content and opens the full page when tapped.
    private func section<Route: Hashable, Content: View>(
        _ title: String,
        count: Int? = nil,
        route: Route,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.headline)
                if let count, count > 0 {
                    Text(count, format: .number).foregroundStyle(.secondary)
                }
            }
            NavigationLink(value: route) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 8) { content() }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(12)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.cardFill)
                }
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
