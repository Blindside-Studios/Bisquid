//
//  AgentDraft.swift
//  Relista
//
//  Created by Nicolas Helbig on 01.01.27.
//

import Foundation
import Observation

/// The unsaved state of the Squidlet editor.
///
/// A plain value, not an `Agent`: editing it can't touch the real Squidlet, and
/// `onChange`/`task(id:)` can tell two versions apart (an object mutated in place always
/// equals itself). It remembers what the editor started from, so saving writes only what was
/// edited and leaves alone anything that changed elsewhere in the meantime.
struct AgentDraft: Codable, Equatable {
    struct Fields: Codable, Equatable {
        var name: String
        var agentDescription: String
        var icon: String
        var model: String
        var systemPrompt: String
        var temperature: Double
        var shownInSidebar: Bool
        var primaryAccentColor: String?
        var secondaryAccentColor: String?
    }

    private let original: Fields
    var fields: Fields
    /// Memory edits not saved yet, in the order they were made.
    var memoryChanges: [MemoryChange] = []

    init(agent: Agent) {
        self.init(fields: Fields(
            name: agent.name,
            agentDescription: agent.agentDescription,
            icon: agent.icon,
            model: agent.model,
            systemPrompt: agent.systemPrompt,
            temperature: agent.temperature,
            shownInSidebar: agent.shownInSidebar,
            primaryAccentColor: agent.primaryAccentColor,
            secondaryAccentColor: agent.secondaryAccentColor
        ))
    }

    init(fields: Fields) {
        self.original = fields
        self.fields = fields
    }

    /// Commits the edits to an existing Squidlet.
    func apply(to agent: Agent) {
        func write<V: Equatable>(_ field: KeyPath<Fields, V>, to target: ReferenceWritableKeyPath<Agent, V>) {
            let value = fields[keyPath: field]
            if value != original[keyPath: field] { agent[keyPath: target] = value }
        }
        write(\.name, to: \.name)
        write(\.agentDescription, to: \.agentDescription)
        write(\.icon, to: \.icon)
        write(\.model, to: \.model)
        write(\.systemPrompt, to: \.systemPrompt)
        write(\.temperature, to: \.temperature)
        write(\.shownInSidebar, to: \.shownInSidebar)
        write(\.primaryAccentColor, to: \.primaryAccentColor)
        write(\.secondaryAccentColor, to: \.secondaryAccentColor)
        if !memoryChanges.isEmpty { agent.memories = agent.memories.applying(memoryChanges) }
    }

    /// Builds a new Squidlet from the draft.
    func makeAgent() -> Agent {
        Agent(
            name: fields.name,
            description: fields.agentDescription,
            icon: fields.icon,
            model: fields.model,
            systemPrompt: fields.systemPrompt,
            temperature: fields.temperature,
            shownInSidebar: fields.shownInSidebar,
            primaryAccentColor: fields.primaryAccentColor,
            secondaryAccentColor: fields.secondaryAccentColor,
            memories: [].applying(memoryChanges)
        )
    }
}

/// Holds the draft in an observable object so the large prompt window on macOS, a separate
/// scene, can edit the same text as the editor and both stay in step.
@Observable
final class AgentEditorModel {
    var draft: AgentDraft

    init(draft: AgentDraft) {
        self.draft = draft
    }
}
