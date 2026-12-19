//
//  WriteMemoryTool.swift
//  Relista
//
//  Created by Nicolas Helbig on 28.02.26.
//

import Foundation

struct WriteMemoryTool: ChatTool {
    /// The agent whose memory to manage, or nil for global memories.
    let agentID: UUID?

    var name: String { "memory" }
    var displayName: String { "Memory" }
    var description: String { "Manage long-term memory for this Squidlet" }
    var icon: String { "brain" }
    var defaultEnabled: Bool { true }

    var definition: [String: Any] {
        [
            "type": "function",
            "function": [
                "name": "memory",
                "description": """
                Manage long-term memories that persist across conversations.
                Saved memories are shown to you under '## Background context' in the system prompt, each prefixed with its ID in brackets, e.g. '- [3f9a1c2e] Prefers metric units'. That list is a snapshot from the start of this response and does not reflect changes you make with this tool.

                Actions:
                - 'add': Save a new fact. Provide 'fact' with the text to store. Use this proactively when the user shares something worth remembering.
                - 'update': Replace an existing memory with corrected text. Provide 'id' and 'fact' with the full new text.
                - 'delete': Remove an existing memory. Provide 'id'.
                - 'review': Get the current memory list with up-to-date IDs.

                An ID belongs to the exact text of a memory, so it changes whenever that memory is updated. 'add' and 'update' return the new ID. Copy IDs exactly and never guess one. To change a memory you already changed in this response, use the ID that call returned, or call 'review' first. If an ID is not found, call 'review' instead of retrying.
                """,
                "parameters": [
                    "type": "object",
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": ["add", "update", "delete", "review"],
                            "description": "The operation to perform"
                        ],
                        "fact": [
                            "type": "string",
                            "description": "Required for 'add' and 'update'. The text of the new or corrected memory."
                        ],
                        "id": [
                            "type": "string",
                            "description": "Required for 'update' and 'delete'. The memory's ID exactly as shown in brackets, e.g. '3f9a1c2e'."
                        ]
                    ],
                    "required": ["action"]
                ]
            ]
        ]
    }

    func inputSummary(from arguments: [String: Any]) -> String {
        let action = arguments["action"] as? String ?? "add"
        switch action {
        case "delete": return "Removed entry"
        case "update": return "Updated entry"
        case "review": return "Reviewed entries"
        default: return "Added entry"
        }
    }

    func execute(arguments: [String: Any]) async throws -> String {
        guard let action = arguments["action"] as? String else {
            throw NSError(domain: "MemoryTool", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing action"])
        }

        switch action {

        case "add":
            guard let fact = arguments["fact"] as? String,
                  !fact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NSError(domain: "MemoryTool", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing or empty fact"])
            }
            await MainActor.run {
                var list = SyncedSettings.memories(for: agentID)
                list.append(fact)
                save(list)
            }
            return "\(fact)\n\nID: `\(SyncedSettings.memoryID(for: fact))`"

        case "delete":
            guard let id = Self.normalizedID(arguments["id"]) else {
                throw NSError(domain: "MemoryTool", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing id for delete"])
            }
            let removed: String? = await MainActor.run {
                var list = SyncedSettings.memories(for: agentID)
                guard let i = Self.index(of: id, in: list) else { return nil }
                let old = list.remove(at: i)
                save(list)
                return old
            }
            guard let removed else { return Self.notFound(id) }
            return removed

        case "update":
            guard let id = Self.normalizedID(arguments["id"]),
                  let fact = arguments["fact"] as? String,
                  !fact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NSError(domain: "MemoryTool", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing id or fact for update"])
            }
            let replaced: String? = await MainActor.run {
                var list = SyncedSettings.memories(for: agentID)
                guard let i = Self.index(of: id, in: list) else { return nil }
                let old = list[i]
                list[i] = fact
                save(list)
                return old
            }
            guard let replaced else { return Self.notFound(id) }
            return "##### Before:\n\(replaced)\n\n\n##### After:\n\(fact)\n\nID: `\(SyncedSettings.memoryID(for: fact))`"

        case "review":
            let list = await MainActor.run { SyncedSettings.memories(for: agentID) }
            return list.isEmpty ? "No memories saved." : SyncedSettings.formattedMemoryList(list)

        default:
            throw NSError(domain: "MemoryTool", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unknown action: \(action)"])
        }
    }

    /// Writes the list back to wherever `SyncedSettings.memories(for:)` read it from.
    /// Read, change and write all happen in one main-actor hop, so nothing can change
    /// the list in between.
    @MainActor
    private func save(_ list: [String]) {
        if let agentID {
            try? AgentManager.shared.updateAgent(agentID) { agent in
                agent.memories = list
            }
        } else {
            SyncedSettings.shared.memories = list
        }
    }

    /// Tolerates the model copying the brackets or changing the case along with the ID.
    private static func normalizedID(_ raw: Any?) -> String? {
        guard let raw = raw as? String else { return nil }
        let id = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]`").union(.whitespacesAndNewlines)).lowercased()
        return id.isEmpty ? nil : id
    }

    /// Identical memories share an ID; removing or replacing the first of them is the same
    /// change as any other.
    private static func index(of id: String, in list: [String]) -> Int? {
        list.firstIndex { SyncedSettings.memoryID(for: $0) == id }
    }

    /// Returned rather than thrown: a throw aborts the whole response, while this lets
    /// the model call 'review' and try again.
    private static func notFound(_ id: String) -> String {
        "No memory with ID '\(id)' exists, so nothing was changed. It may have been edited or removed since you saw it. Call 'review' for the current IDs."
    }
}
