//
//  SyncedSettings.swift
//  Relista
//
//  Created by Nicolas Helbig on 01.02.26.
//

import Foundation
import Combine
import CryptoKit

@MainActor
final class SyncedSettings: ObservableObject {
    static let shared = SyncedSettings()

    private let store = NSUbiquitousKeyValueStore.default

    private enum Keys {
        static let defaultModel = "AppDefaultModel"
        static let defaultInstructions = "DefaultAssistantInstructions"
        static let userName = "UIUserName"
        static let memories = "GlobalMemories"
        static let temperature = "DefaultAssistantTemperature"
        static let suppressEmDashes = "SuppressEmDashes"
        static let wikiEntries = "WikiEntries"
        static let smartGroundingUseWebSearch = "SmartGroundingUseWebSearch"
        static let useExplicitPromptCaching = "UseExplicitPromptCaching"
    }

    @Published var defaultModel: String {
        didSet {
            store.set(defaultModel, forKey: Keys.defaultModel)
            store.synchronize()
        }
    }

    @Published var defaultInstructions: String {
        didSet {
            store.set(defaultInstructions, forKey: Keys.defaultInstructions)
            store.synchronize()
        }
    }

    @Published var userName: String {
        didSet {
            store.set(userName, forKey: Keys.userName)
            store.synchronize()
        }
    }

    @Published var memories: [String] {
        didSet {
            store.set(memories, forKey: Keys.memories)
            store.synchronize()
        }
    }
    
    @Published var temperature: Double {
        didSet {
            store.set(temperature, forKey: Keys.temperature)
            store.synchronize()
        }
    }

    @Published var suppressEmDashes: Bool {
        didSet {
            store.set(suppressEmDashes, forKey: Keys.suppressEmDashes)
            store.synchronize()
        }
    }

    @Published var wikiEntries: [WikiEntry] {
        didSet {
            if let data = try? JSONEncoder().encode(wikiEntries) {
                store.set(data, forKey: Keys.wikiEntries)
                store.synchronize()
            }
        }
    }

    @Published var smartGroundingUseWebSearch: Bool {
        didSet {
            store.set(smartGroundingUseWebSearch, forKey: Keys.smartGroundingUseWebSearch)
            store.synchronize()
        }
    }
    
    @Published var useExplicitPromptCaching: Bool{
        didSet {
            store.set(useExplicitPromptCaching, forKey: Keys.useExplicitPromptCaching)
            store.synchronize()
        }
    }

    private init() {
        // Load initial values from iCloud KVS, with defaults
        self.defaultModel = store.string(forKey: Keys.defaultModel) ?? "mistral-medium-latest"
        self.defaultInstructions = store.string(forKey: Keys.defaultInstructions) ?? ""
        self.userName = store.string(forKey: Keys.userName) ?? ""
        self.memories = store.array(forKey: Keys.memories) as? [String] ?? []
        self.temperature = store.object(forKey: Keys.temperature) != nil ? store.double(forKey: Keys.temperature) : 0.35
        self.suppressEmDashes = store.object(forKey: Keys.suppressEmDashes) != nil ? store.bool(forKey: Keys.suppressEmDashes) : false
        if let data = store.data(forKey: Keys.wikiEntries),
           let decoded = try? JSONDecoder().decode([WikiEntry].self, from: data) {
            self.wikiEntries = decoded
        } else {
            self.wikiEntries = []
        }
        self.smartGroundingUseWebSearch = store.object(forKey: Keys.smartGroundingUseWebSearch) != nil ? store.bool(forKey: Keys.smartGroundingUseWebSearch) : true
        self.useExplicitPromptCaching = store.object(forKey: Keys.useExplicitPromptCaching) != nil ? store.bool(forKey: Keys.useExplicitPromptCaching) : true

        // Listen for external changes (from other devices)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(storeDidChange),
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store
        )

        // Trigger initial sync
        store.synchronize()
    }

    @objc private func storeDidChange(_ notification: Notification) {
        Task { @MainActor in
            // Update published properties from store
            if let newModel = store.string(forKey: Keys.defaultModel), newModel != defaultModel {
                defaultModel = newModel
            }
            if let newInstructions = store.string(forKey: Keys.defaultInstructions), newInstructions != defaultInstructions {
                defaultInstructions = newInstructions
            }
            if let newUserName = store.string(forKey: Keys.userName), newUserName != userName {
                userName = newUserName
            }
            if let newMemories = store.array(forKey: Keys.memories) as? [String], newMemories != memories {
                memories = newMemories
            }
            if let newTemperature = store.double(forKey: Keys.temperature) as Double?, newTemperature != temperature {
                temperature = newTemperature
            }
            let newSuppressEmDashes = store.bool(forKey: Keys.suppressEmDashes)
            if newSuppressEmDashes != suppressEmDashes {
                suppressEmDashes = newSuppressEmDashes
            }
            if let data = store.data(forKey: Keys.wikiEntries),
               let decoded = try? JSONDecoder().decode([WikiEntry].self, from: data),
               decoded != wikiEntries {
                wikiEntries = decoded
            }
            if store.object(forKey: Keys.smartGroundingUseWebSearch) != nil {
                let newValue = store.bool(forKey: Keys.smartGroundingUseWebSearch)
                if newValue != smartGroundingUseWebSearch {
                    smartGroundingUseWebSearch = newValue
                }
            }
            if store.object(forKey: Keys.useExplicitPromptCaching) != nil {
                let newValue = store.bool(forKey: Keys.useExplicitPromptCaching)
                if newValue != useExplicitPromptCaching {
                    useExplicitPromptCaching = newValue
                }
            }
        }
    }

    /// The memory list a context sees: the global list for the default assistant, only the
    /// Squidlet's own list otherwise. The memory tool edits exactly this list, so injection
    /// and tool can never disagree about which list an ID refers to.
    static func memories(for agentID: UUID?) -> [String] {
        guard let agentID else { return shared.memories }
        return AgentManager.getAgent(fromUUID: agentID)?.memories ?? []
    }

    /// Applies one memory edit to the list `memories(for:)` reads, effective immediately.
    static func changeMemories(for agentID: UUID?, _ change: MemoryChange) {
        if let agentID {
            try? AgentManager.shared.updateAgent(agentID) { change.apply(to: &$0.memories) }
        } else {
            change.apply(to: &shared.memories)
        }
    }

    /// The instructions a context uses: the default ones without a Squidlet, its own otherwise.
    static func systemPrompt(for agentID: UUID?) -> String {
        guard let agentID else { return shared.defaultInstructions }
        return AgentManager.getAgent(fromUUID: agentID)?.systemPrompt ?? ""
    }

    static func setSystemPrompt(_ prompt: String, for agentID: UUID?) {
        if let agentID {
            try? AgentManager.shared.updateAgent(agentID) { $0.systemPrompt = prompt }
        } else {
            shared.defaultInstructions = prompt
        }
    }

    /// Short ID for a memory, derived from its text. Content-addressed rather than
    /// positional, so it survives reordering, deletions and edits to other memories, and an
    /// ID the model read before the memory changed (in the UI, on another device, or by an
    /// earlier tool call) simply stops matching instead of hitting a different memory.
    /// SHA-256 rather than `hashValue`, which is seeded per launch.
    nonisolated static func memoryID(for text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .prefix(4)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// One `- [id] text` line per memory, as injected and as returned by the memory tool's review.
    nonisolated static func formattedMemoryList(_ memories: [String]) -> String {
        memories.map { "- [\(memoryID(for: $0))] \($0)" }.joined(separator: "\n")
    }

    /// Builds the memory suffix to append to a system message.
    static func memoryContext(for agentID: UUID?) -> String {
        let all = memories(for: agentID)
        guard !all.isEmpty else { return "" }
        return """

        ## Background context
        The following is background information about the user, derived from past conversations or user input. \
        Use it only when directly relevant to the current message - do not reference, repeat, or \
        acknowledge it otherwise. Most messages will not require most or any of this context at all. \
        The bracketed ID before each entry is only for the memory tool; never mention it. \
        Keep in mind that memories added earlier in this current conversation, are also included here.

        \(formattedMemoryList(all))
        """
    }
}
