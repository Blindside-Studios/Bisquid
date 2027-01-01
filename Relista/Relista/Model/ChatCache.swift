//
//  ChatCache.swift
//  Relista
//
//  Created by Nicolas Helbig on 07.11.25.
//

import Foundation
import Observation
import BackgroundTasks
import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// Keeps the app running for a short while (about 30 seconds) after it's backgrounded. Used when
/// a generation can't run as a continued processing task, which needs iOS 26.
private final class BackgroundTimeAssertion {
    private var taskID = UIBackgroundTaskIdentifier.invalid

    init(onExpiration: @escaping () -> Void) {
        taskID = UIApplication.shared.beginBackgroundTask { [weak self] in
            onExpiration()
            self?.end()
        }
    }

    func end() {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
        taskID = .invalid
    }
}
#endif

/// Represents a loaded chat in memory with its messages and metadata
@Observable
class LoadedChat: Identifiable {
    let id: UUID
    var messages: [Message]
    var isGenerating: Bool
    var isBeingViewed: Bool

    init(id: UUID, messages: [Message] = [], isGenerating: Bool = false, isBeingViewed: Bool = false) {
        self.id = id
        self.messages = messages
        self.isGenerating = isGenerating
        self.isBeingViewed = isBeingViewed
    }
}

/// Manages chat state and message generation for all conversations
/// This centralizes chat data so it can be accessed and modified even when not actively displayed
@Observable
class ChatCache {
    static let shared = ChatCache()

    /// indicate loading state used in UI
    var isLoading: Bool = false
    var loadingProgress: Double = 0.0

    /// All conversations (metadata only)
    var conversations: [Conversation] = []

    /// Dictionary mapping conversation IDs to their loaded chat data
    private(set) var loadedChats: [UUID: LoadedChat] = [:]

    /// Currently active/viewed conversation ID
    var activeConversationID: UUID?

    /// Dictionary tracking cancellation requests for conversations
    private var cancellationFlags: [UUID: Bool] = [:]

    /// Per-conversation last-known topmost-visible message ID, used to restore scroll
    /// position when ChatWindow is rebuilt (e.g., on iPad rotation when UnifiedSplitView
    /// swaps its view tree). In-memory only — not persisted across app launches.
    @ObservationIgnored var lastTopMessageID: [UUID: UUID] = [:]

    #if os(iOS)
    private struct PendingGeneration {
        let chat: LoadedChat
        let conversationID: UUID
        let modelName: String
        let agent: UUID?
        let apiKey: String
        let withHapticFeedback: Bool
        let isChatNew: Bool
        let onCompletion: (() -> Void)?
        let tools: [any ChatTool]
        let newMessageUUID: UUID
    }

    private var pendingGenerationsQueue: [PendingGeneration] = []
    private var hasRegisteredBackgroundTasks = false
    private static let backgroundTaskIdentifier =
        "\(Bundle.main.bundleIdentifier!).response-background-generation"
    #endif

    private init() {
        // Load conversations from disk on init
        do {
            try DatabaseManager.initializeStorage()
            conversations = try DatabaseManager.loadIndex()
        } catch {
            print("Error loading conversations: \(error)")
        }
    }

    // MARK: - Conversation Management

    /// Gets a conversation by ID
    func getConversation(for id: UUID) -> Conversation? {
        return conversations.first(where: { $0.id == id })
    }

    /// Creates a new conversation (not shown in sidebar until first message is sent)
    func createConversation(modelUsed: String = "mistralai/mistral-medium-3.1", agentUsed: UUID?) -> Conversation {
        var model = modelUsed
        if (agentUsed != nil){
            let newModel = AgentManager.getAgent(fromUUID: agentUsed!)!.model
            model = newModel
        }

        let newConversation = Conversation(
            id: UUID(),
            title: "New Conversation",
            lastInteracted: Date.now,
            modelUsed: model,
            agentUsed: agentUsed,
            isArchived: false,
            hasMessages: false
        )

        conversations.append(newConversation)
        return newConversation
    }

    /// Syncs a conversation (saves index and updates metadata)
    func syncConversation(id: UUID) {
        guard let conversation = getConversation(for: id) else { return }

        // Update lastModified before saving
        conversation.lastModified = Date.now

        // Save index
        do {
            try DatabaseManager.saveIndex(conversations: conversations)
        } catch {
            print("Error saving conversation index: \(error)")
        }
    }

    /// Renames a conversation
    func renameConversation(id: UUID, to newTitle: String) {
        guard let conversation = getConversation(for: id) else { return }
        conversation.title = newTitle
        conversation.lastModified = Date.now

        do {
            try DatabaseManager.saveIndex(conversations: conversations)
        } catch {
            print("Error saving renamed conversation: \(error)")
        }
    }

    func setArchiveStatus(id: UUID, to status: Bool){
        guard let conversation = getConversation(for: id) else { return }
        conversation.isArchived = status
        conversation.lastModified = Date.now

        do {
            try DatabaseManager.saveIndex(conversations: conversations)
        } catch {
            print("Error saving (un)archived conversation: \(error)")
        }
    }

    /// Deletes a conversation
    func deleteConversation(id: UUID) {
        // Force-remove from the loaded cache, even if it's being viewed or generating — the
        // conversation is being destroyed either way, and this drops every in-memory
        // reference to its Message objects *before* they're deleted from the SwiftData
        // context below. Skipping this (or ordering it after the DB delete) is what caused
        // the "detached from context without resolving attribute faults" crash: something
        // was still holding and reading those same Message instances after their backing
        // rows were gone.
        loadedChats.removeValue(forKey: id)
        if activeConversationID == id {
            activeConversationID = nil
        }

        // Remove from array
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations.remove(at: index)
        }

        // Delete from disk
        do {
            try DatabaseManager.deleteConversation(id: id)
            try DatabaseManager.saveIndex(conversations: conversations)
        } catch {
            print("Error deleting conversation: \(error)")
        }
    }

    /// Drops every in-memory reference to loaded chats/conversations — the bulk version of
    /// the ordering `deleteConversation` documents above, needed before a full-store wipe
    /// (e.g. restoring from a backup) so nothing is left holding Message/Conversation
    /// instances after their backing rows are deleted from the SwiftData context.
    func resetAllLoadedState() {
        loadedChats = [:]
        activeConversationID = nil
        conversations = []
    }

    // MARK: - Chat Loading/Unloading

    /// Loads or retrieves a chat from cache
    func getChat(for id: UUID) -> LoadedChat {
        if let existing = loadedChats[id] {
            // Already loaded - return it
            return existing
        }

        // Try loading from local disk cache first
        do {
            let messages = try DatabaseManager.loadMessages(for: id)
            let chat = LoadedChat(id: id, messages: messages)
            loadedChats[id] = chat

            if !messages.isEmpty {
                print("📂 Loaded \(messages.count) cached message(s) for \(id.uuidString.prefix(8))")
            } else {
                print("📭 No local messages for \(id.uuidString.prefix(8))")
            }

            return chat
        } catch {
            print("⚠️ No local cache for \(id.uuidString.prefix(8)): \(error)")
            // No local cache exists - create empty chat
            let chat = LoadedChat(id: id)
            loadedChats[id] = chat
            return chat
        }
    }


    /// Marks a chat as being actively viewed
    func setViewing(id: UUID, isViewing: Bool) {
        getChat(for: id).isBeingViewed = isViewing

        if isViewing {
            activeConversationID = id
        } else if activeConversationID == id {
            activeConversationID = nil
        }

        // Unload chats that are no longer needed
        cleanupUnusedChats()
    }

    /// Removes chats from memory that aren't being viewed or generating
    private func cleanupUnusedChats() {
        let idsToRemove = loadedChats.filter { id, chat in
            !chat.isBeingViewed && !chat.isGenerating
        }.map { $0.key }

        for id in idsToRemove {
            loadedChats.removeValue(forKey: id)
        }
    }

    /// Forces a chat to be unloaded from memory
    func unloadChat(id: UUID) {
        guard let chat = loadedChats[id] else { return }

        // Only unload if not being viewed or generating
        if !chat.isBeingViewed && !chat.isGenerating {
            loadedChats.removeValue(forKey: id)
        }
    }

    // MARK: - Message Generation

    /// Cancels ongoing message generation for a conversation
    /// The cleanup code (saving messages and naming chat) will still execute
    func cancelGeneration(for conversationID: UUID) {
        cancellationFlags[conversationID] = true
    }

    /// Sends a message and generates a response in the background
    /// Returns immediately, updates happen asynchronously via Observable updates
    func sendMessage(
        modelName: String,
        agent: UUID?,
        inputText: String,
        to conversationID: UUID,
        apiKey: String,
        withHapticFeedback: Bool = true,
        onCompletion: (() -> Void)? = nil,
        tools: [any ChatTool] = [],
        attachments: [(data: Data, fileExtension: String)] = []
    ) {
        let chat = getChat(for: conversationID)
        guard let conversation = getConversation(for: conversationID) else { return }

        // Debug: Log conversation state BEFORE any changes
        print("📨 sendMessage called for conversation \(conversationID.uuidString.prefix(8))")
        print("  Before: hasMessages=\(conversation.hasMessages), messages.count=\(chat.messages.count)")

        // If this is the first message, mark conversation as having messages
        let isChatNew = !conversation.hasMessages
        if isChatNew {
            print("  🆕 This is the FIRST message for this conversation")
            conversation.hasMessages = true
            // Ensure this conversation stays as the active one and is marked as being viewed
            activeConversationID = conversationID
            chat.isBeingViewed = true
            // Save index immediately so it appears in sidebar
            do {
                try DatabaseManager.saveIndex(conversations: conversations)
                print("  ✓ Index saved (hasMessages now true)")
            } catch {
                print("  ❌ Error saving conversation index: \(error)")
            }
        } else {
            print("  ↩️ Conversation already has messages (hasMessages=true)")
        }

        // Save any attached images and collect their filenames
        var attachmentLinks: [String] = []
        for attachment in attachments {
            if let filename = try? AttachmentManager.saveImage(
                attachment.data,
                fileExtension: attachment.fileExtension,
                for: conversationID) {
                attachmentLinks.append(filename)
            }
        }

        // Add user message
        let userMsg = Message(
            id: UUID(),
            text: inputText,
            role: .user,
            attachmentLinks: attachmentLinks,
            timeStamp: .now,
            lastModified: Date.now,
            conversationID: conversationID
        )
        chat.messages.append(userMsg)
        conversation.lastInteracted = Date.now
        conversation.lastModified = Date.now
        conversation.agentUsed = agent
        conversation.modelUsed = modelName

        // Save user message immediately
        saveMessages(for: conversationID)
        print("  ✓ Message saved to disk (now \(chat.messages.count) total messages)")

        // Debug: Verify message was actually written to disk
        if let diskMessages = try? DatabaseManager.loadMessages(for: conversationID) {
            print("  📁 Verified on disk: \(diskMessages.count) messages")
            if diskMessages.count != chat.messages.count {
                print("  ⚠️ MISMATCH: Memory has \(chat.messages.count) but disk has \(diskMessages.count)")
            }
        }

        startGeneration(
            chat: chat,
            conversationID: conversationID,
            modelName: modelName,
            agent: agent,
            apiKey: apiKey,
            withHapticFeedback: withHapticFeedback,
            isChatNew: isChatNew,
            onCompletion: onCompletion,
            tools: tools
        )
    }

    func sendMessageAsSystem(
        inputText: String,
        to conversationID: UUID,
        ) {
        let chat = getChat(for: conversationID)
        guard let conversation = getConversation(for: conversationID) else { return }

        // Add user message
        let userMsg = Message(
            id: UUID(),
            text: inputText,
            role: .system,
            attachmentLinks: [],
            timeStamp: .now,
            lastModified: Date.now,
            conversationID: conversationID
        )
        chat.messages.append(userMsg)
        conversation.lastInteracted = Date.now
        conversation.lastModified = Date.now

        // Save system message immediately
        if conversation.hasMessages {
            saveMessages(for: conversationID)
        }
    }

    // MARK: - Regenerate & Edit

    /// Removes all messages from the given message ID onward (inclusive), deletes them from
    /// the store, and saves. Deleting from the store (not just the in-memory array) matters
    /// because `refreshMessages` re-fetches from disk on remote-change notifications — a
    /// message only removed in memory would still be there to resurrect it.
    func truncateMessages(for conversationID: UUID, from messageID: UUID) {
        let chat = getChat(for: conversationID)
        guard let index = chat.messages.firstIndex(where: { $0.id == messageID }) else { return }
        let removedIDs = chat.messages[index...].map(\.id)
        chat.messages.removeSubrange(index...)
        do {
            try DatabaseManager.deleteMessages(ids: removedIDs)
        } catch {
            print("Error deleting truncated messages for \(conversationID): \(error)")
        }
        saveMessages(for: conversationID)
    }

    /// Removes the target assistant message (and all subsequent messages) then regenerates.
    func regenerateMessage(
        messageID: UUID,
        modelName: String,
        agent: UUID?,
        apiKey: String,
        for conversationID: UUID,
        withHapticFeedback: Bool = true,
        tools: [any ChatTool] = []
    ) {
        let chat = getChat(for: conversationID)
        guard !chat.isGenerating else { return }
        guard let index = chat.messages.firstIndex(where: { $0.id == messageID }),
              chat.messages[index].role == .assistant else { return }
        let removedIDs = chat.messages[index...].map(\.id)
        chat.messages.removeSubrange(index...)
        do {
            try DatabaseManager.deleteMessages(ids: removedIDs)
        } catch {
            print("Error deleting regenerated messages for \(conversationID): \(error)")
        }
        saveMessages(for: conversationID)
        startGeneration(
            chat: chat,
            conversationID: conversationID,
            modelName: modelName,
            agent: agent,
            apiKey: apiKey,
            withHapticFeedback: withHapticFeedback,
            isChatNew: false,
            tools: tools
        )
    }

    #if os(iOS)
    /// Registers the background-task handler. Must be called exactly once per app launch,
    /// before the app finishes launching. Subsequent calls are no-ops.
    /// The identifier must match BGTaskSchedulerPermittedIdentifiers in Info.plist exactly —
    /// wildcards are not supported.
    /// Before iOS 26 there is nothing to register, and generations run in-process.
    func registerBackgroundTasks() {
        guard #available(iOS 26.0, *), !hasRegisteredBackgroundTasks else { return }
        hasRegisteredBackgroundTasks = true

        let didRegister = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.backgroundTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let self, let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.runNextPendingGeneration(for: task)
        }

        if !didRegister {
            print("⚠️ BGTaskScheduler failed to register \(Self.backgroundTaskIdentifier). Check Info.plist's BGTaskSchedulerPermittedIdentifiers.")
        }
    }

    @available(iOS 26.0, *)
    private func runNextPendingGeneration(for task: BGContinuedProcessingTask) {
        guard !pendingGenerationsQueue.isEmpty else {
            task.setTaskCompleted(success: false)
            return
        }
        let pending = pendingGenerationsQueue.removeFirst()

        task.progress.totalUnitCount = 100
        task.progress.completedUnitCount = 0

        task.expirationHandler = { [weak self] in
            self?.cancellationFlags[pending.conversationID] = true
        }

        sendToProvider(
            chat: pending.chat,
            conversationID: pending.conversationID,
            modelName: pending.modelName,
            agent: pending.agent,
            apiKey: pending.apiKey,
            withHapticFeedback: pending.withHapticFeedback,
            isChatNew: pending.isChatNew,
            onCompletion: pending.onCompletion,
            tools: pending.tools,
            newMessageUUID: pending.newMessageUUID,
            onProgressUpdate: { progress, subtitle in
                task.progress.completedUnitCount = Int64(progress)
                task.updateTitle("Receiving response", subtitle: subtitle)
            },
            onCompleteCallback: { completed in
                task.setTaskCompleted(success: completed)
            }
        )
    }

    /// Hands the generation to the system so it can finish in the background.
    /// Returns false if the system refuses it.
    @available(iOS 26.0, *)
    private func submitBackgroundGeneration(_ pending: PendingGeneration) -> Bool {
        pendingGenerationsQueue.append(pending)

        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.backgroundTaskIdentifier,
            title: "Receiving response",
            subtitle: "\(pending.agent == nil ? "Bisquid" : AgentManager.getUIAgentName(fromUUID: pending.agent!)) is preparing"
        )

        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            print("Failed to submit background task: \(error) — running in-process")
            // Remove the work item we just enqueued (it's the last one).
            if let idx = pendingGenerationsQueue.lastIndex(where: { $0.newMessageUUID == pending.newMessageUUID }) {
                pendingGenerationsQueue.remove(at: idx)
            }
            return false
        }
    }
    #endif

    /// Core generation loop — shared by sendMessage and regenerateMessage.
    private func startGeneration(
        chat: LoadedChat,
        conversationID: UUID,
        modelName: String,
        agent: UUID?,
        apiKey: String,
        withHapticFeedback: Bool,
        isChatNew: Bool,
        onCompletion: (() -> Void)? = nil,
        tools: [any ChatTool]
    ) {
        #if os(iOS)
        let newMessageUUID = UUID()
        let pending = PendingGeneration(
            chat: chat,
            conversationID: conversationID,
            modelName: modelName,
            agent: agent,
            apiKey: apiKey,
            withHapticFeedback: withHapticFeedback,
            isChatNew: isChatNew,
            onCompletion: onCompletion,
            tools: tools,
            newMessageUUID: newMessageUUID
        )
        if #available(iOS 26.0, *), submitBackgroundGeneration(pending) { return }

        // Run in-process if the system can't take the generation, so the user still gets a response.
        let backgroundTime = BackgroundTimeAssertion { [weak self] in
            self?.cancellationFlags[conversationID] = true
        }
        sendToProvider(
            chat: chat,
            conversationID: conversationID,
            modelName: modelName,
            agent: agent,
            apiKey: apiKey,
            withHapticFeedback: withHapticFeedback,
            isChatNew: isChatNew,
            onCompletion: onCompletion,
            tools: tools,
            newMessageUUID: newMessageUUID,
            onProgressUpdate: { _, _ in },
            onCompleteCallback: { _ in backgroundTime.end() }
        )
        #else
        sendToProvider(
            chat: chat,
            conversationID: conversationID,
            modelName: modelName,
            agent: agent,
            apiKey: apiKey,
            withHapticFeedback: withHapticFeedback,
            isChatNew: isChatNew,
            onCompletion: onCompletion,
            tools: tools,
            newMessageUUID: UUID(),
            onProgressUpdate: { _, _ in },
            onCompleteCallback: { _ in }
        )
        #endif
    }
    
    private func sendToProvider(
        chat: LoadedChat,
        conversationID: UUID,
        modelName: String,
        agent: UUID?,
        apiKey: String,
        withHapticFeedback: Bool,
        isChatNew: Bool,
        onCompletion: (() -> Void)? = nil,
        tools: [any ChatTool],
        newMessageUUID: UUID,
        onProgressUpdate: ((Double, String) -> Void)? = nil,
        onCompleteCallback: ((Bool) -> Void)? = nil
    ) {
        chat.isGenerating = true
        cancellationFlags[conversationID] = false
        var progressMade = 0.0
        let maxStreamingProgress = 90.0
        let tokenValue = 1.0/200.0
        let toolValue = 1.0/10.0
        let reasoningValue = 1.0/2000.0
        let agentName = agent == nil ? "Bisquid" : AgentManager.getUIAgentName(fromUUID: agent!)

        Task {
            do {
                // Determine provider from model
                // Deactivated because we only support Mistral now - if we ever want to reactivate this, check ModelPicker.swift because we need to resolve hardcoded Mistral models
                /*let model = ModelList.getModelFromSlug(slug: modelName)
                let stream: AsyncThrowingStream<StreamChunk, Error>

                switch model.provider {
                case .anthropic:
                    let service = Claude(apiKey: apiKey)
                    stream = try await service.streamMessage(messages: chat.messages, modelName: modelName, agent: agent, tools: tools)
                default:
                    let service = Mistral(apiKey: apiKey)
                    stream = try await service.streamMessage(messages: chat.messages, modelName: modelName, agent: agent, tools: tools)
                }*/
                
                let service = Mistral(apiKey: apiKey)

                // Captured by the smart grounding callback before the stream is returned,
                // so it's available when we create the assistant message below.
                var capturedGrounding: String?
                let stream = try await service.streamMessage(
                    messages: chat.messages,
                    modelName: modelName,
                    agent: agent,
                    tools: tools,
                    onSmartGroundingGenerated: { injection in
                        capturedGrounding = injection
                    },
                    threadID: chat.id
                )

                // Attach the injection as a MessageAnnotation so it persists with the
                // assistant message and can be rendered in the toolbar.
                let initialAnnotations: [MessageAnnotation]? = capturedGrounding.map { injection in
                    [MessageAnnotation(
                        type: "smart_grounding",
                        urlCitation: URLCitation(
                            url: "",
                            title: "system_smart_grounding",
                            content: injection,
                            startIndex: nil,
                            endIndex: nil
                        )
                    )]
                }

                // Create blank assistant message
                let assistantMsg = Message(
                    id: newMessageUUID,
                    text: "",
                    role: .assistant,
                    modelUsed: modelName,
                    attachmentLinks: [],
                    timeStamp: Date.now.addingTimeInterval(0.001),
                    lastModified: Date.now,
                    annotations: initialAnnotations,
                    conversationID: conversationID
                )

                await MainActor.run {
                    chat.messages.append(assistantMsg)
                }

                let assistantIndex = chat.messages.count - 1

                // Haptic feedback setup
                #if os(iOS)
                var chunkCount = 0
                let maxHapticChunks = 400 // Number of chunks to provide haptic feedback for
                #endif

                // Stream response chunks
                for try await chunk in stream {
                    // Check for cancellation request
                    if cancellationFlags[conversationID] == true {
                        print("🛑 Generation cancelled for \(conversationID.uuidString.prefix(8))")
                        break
                    }

                    await MainActor.run {
                        var updatedMessage = chat.messages[assistantIndex]

                        switch chunk {
                        case .thinkingChunk(let text):
                            if updatedMessage.contentBlocks == nil {
                                updatedMessage.contentBlocks = [.thinking(ThinkingBlock(text: text, isLoading: true))]
                            } else {
                                let lastIndex = updatedMessage.contentBlocks!.count - 1
                                if case .thinking(var tb) = updatedMessage.contentBlocks![lastIndex] {
                                    tb.text += text
                                    updatedMessage.contentBlocks![lastIndex] = .thinking(tb)
                                } else {
                                    updatedMessage.contentBlocks!.append(.thinking(ThinkingBlock(text: text, isLoading: true)))
                                }
                            }
                            updatedMessage.lastModified = Date.now
                            
                            let remainingProgress = maxStreamingProgress - progressMade
                            let additionalProgress = remainingProgress * reasoningValue
                            progressMade += additionalProgress
                            onProgressUpdate?(progressMade, "\(agentName) is thinking…")

                        case .content(let rawText):
                            // we do this on render-time now to prevet complications
                            // let text = SyncedSettings.shared.suppressEmDashes
                            //     ? rawText.replacingOccurrences(of: "—", with: "–")
                            //     : rawText
                            let text = rawText
                            updatedMessage.text += text
                            updatedMessage.lastModified = Date.now

                            if updatedMessage.contentBlocks != nil {
                                let lastIndex = updatedMessage.contentBlocks!.count - 1
                                if case .thinking(var tb) = updatedMessage.contentBlocks![lastIndex] {
                                    // Thinking is done — mark complete and start a new text block
                                    tb.isLoading = false
                                    updatedMessage.contentBlocks![lastIndex] = .thinking(tb)
                                    updatedMessage.contentBlocks!.append(.text(text))
                                } else if case .text(let existing) = updatedMessage.contentBlocks![lastIndex] {
                                    updatedMessage.contentBlocks![lastIndex] = .text(existing + text)
                                } else {
                                    updatedMessage.contentBlocks!.append(.text(text))
                                }
                            }

                            // Haptic feedback with decreasing intensity
                            #if os(iOS)
                            if withHapticFeedback && chunkCount < maxHapticChunks {
                                let intensity = 0.75 - (Double(chunkCount) / Double(maxHapticChunks))
                                self.triggerHapticFeedback(intensity: intensity)
                                chunkCount += 1
                            }
                            #endif
                            
                            let remainingProgress = maxStreamingProgress - progressMade
                            let additionalProgress = remainingProgress * tokenValue
                            progressMade += additionalProgress
                            onProgressUpdate?(progressMade, "\(agentName) is typing…")

                        case .toolUseStarted(let id, let toolName, let displayName, let icon, let inputSummary):
                            let newToolBlock = MessageContentBlock.toolUse(ToolUseBlock(id: id, toolName: toolName, displayName: displayName, icon: icon, inputSummary: inputSummary, result: nil, isLoading: true))
                            if updatedMessage.contentBlocks == nil {
                                // First tool block — seed with any pre-tool text
                                updatedMessage.contentBlocks = [.text(updatedMessage.text), newToolBlock]
                            } else {
                                // Cap any in-flight thinking block — reasoning interrupted by a tool call
                                let lastIndex = updatedMessage.contentBlocks!.count - 1
                                if case .thinking(var tb) = updatedMessage.contentBlocks![lastIndex], tb.isLoading {
                                    tb.isLoading = false
                                    updatedMessage.contentBlocks![lastIndex] = .thinking(tb)
                                }
                                // Additional tool block — append without overwriting existing blocks
                                updatedMessage.contentBlocks!.append(newToolBlock)
                            }
                            updatedMessage.lastModified = Date.now
                            print("🔧 Tool use started: \(toolName) — \(inputSummary)")
                            
                            onProgressUpdate?(progressMade, "\(agentName) is using \(displayName)…")

                        case .toolResultReceived(let id, let result):
                            guard var blocks = updatedMessage.contentBlocks else { break }
                            for i in blocks.indices {
                                if case .toolUse(var tb) = blocks[i], tb.id == id {
                                    tb.result = result
                                    tb.isLoading = false
                                    blocks[i] = .toolUse(tb)
                                    break
                                }
                            }
                            updatedMessage.contentBlocks = blocks
                            updatedMessage.lastModified = Date.now
                            print("📎 Tool result received for id: \(id)")
                    
                            let remainingProgress = maxStreamingProgress - progressMade
                            let additionalProgress = remainingProgress * toolValue
                            progressMade += additionalProgress
                            onProgressUpdate?(progressMade, "\(agentName) is typing…")

                        case .annotations(let annotations):
                            // Preserve smart_grounding annotations (added pre-stream) when
                            // the model sends citation annotations.
                            let grounding = (updatedMessage.annotations ?? []).filter { $0.type == "smart_grounding" }
                            updatedMessage.annotations = grounding + annotations
                            updatedMessage.lastModified = Date.now
                            print("📎 Received \(annotations.count) annotation(s) for message")
                            
                            let remainingProgress = maxStreamingProgress - progressMade
                            let additionalProgress = remainingProgress * tokenValue
                            progressMade += additionalProgress
                            onProgressUpdate?(progressMade, "\(agentName) is annotating…")
                        }

                        chat.messages[assistantIndex] = updatedMessage
                    }
                }

                onProgressUpdate?(90.0, "Response is ready. Saving...")
                
                // Generation complete - save and cleanup
                await RelistaApp.refreshContent()
                await MainActor.run {
                    chat.isGenerating = false
                    cancellationFlags[conversationID] = false

                    chat.messages[chat.messages.count - 1].timeStamp = .now
                    getConversation(for: conversationID)?.lastInteracted = Date.now
                    getConversation(for: conversationID)?.lastModified = Date.now

                    saveMessages(for: conversationID)
                    syncConversation(id: conversationID)
                    onCompletion?()

                    cleanupUnusedChats()
                }

                if isChatNew {
                    if let conv = getConversation(for: conversationID) {
                        // todo: do this
                        var cleaned = (try? await Mistral(apiKey: KeychainHelper.shared.mistralAPIKey).generateChatName(messages: chat.messages)) ?? conv.title
                        // remove everything inside and including asterisks (role play stage directions)
                            .replacingOccurrences(of: #"\*[^*]*\*"#, with: "", options: .regularExpression)
                        // remove remaining standalone asterisks
                            .replacingOccurrences(of: "*", with: "")
                        // replace em dashes with spaced hyphens
                            .replacingOccurrences(of: "—", with: " - ")
                        // trim whitespace
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        
                        // remove leading/trailing quotes
                        if cleaned.hasPrefix("\"") { cleaned.removeFirst() }
                        if cleaned.hasSuffix("\"") { cleaned.removeLast() }
                        // keep only the first line
                        if let firstLine = cleaned.components(separatedBy: "\n").first {
                            cleaned = firstLine
                        }
                        
                        // clean up multiple spaces
                        cleaned = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                        
                        conv.title = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                // save again to make sure it saves our chat title
                try? DatabaseManager.saveIndex(conversations: conversations)

                #if os(iOS)
                // provide haptic feedback that message is done generating
                if withHapticFeedback {
                    let feedbackGenerator = UINotificationFeedbackGenerator()
                    feedbackGenerator.notificationOccurred(.success)
                }
                #endif
                
                onProgressUpdate?(100.0, "Generation completed")
                onCompleteCallback?(true)

            } catch {
                await MainActor.run {
                    chat.isGenerating = false
                    cancellationFlags[conversationID] = false
                    print("Error generating message: \(error)")
                    #if os(iOS)
                    // provide haptic feedback that message failed generating
                    if withHapticFeedback {
                        let feedbackGenerator = UINotificationFeedbackGenerator()
                        feedbackGenerator.notificationOccurred(.error)
                    }
                    #endif
                    cleanupUnusedChats()
                    onProgressUpdate?(100.0, "Failed to generate message")
                }
                onCompleteCallback?(false)
            }
        }
    }

    // MARK: - Persistence

    func saveMessages(for id: UUID) {
        guard let chat = loadedChats[id] else { return }

        do {
            try DatabaseManager.saveMessages(for: id, messages: chat.messages)
        } catch {
            print("Error saving messages for \(id): \(error)")
        }
    }

    // MARK: - Haptic Feedback

    #if os(iOS)
    /// Triggers haptic feedback with varying intensity (1.0 = strongest, 0.0 = weakest)
    private func triggerHapticFeedback(intensity: Double) {
        let clampedIntensity = max(0.0, min(1.0, intensity))

        // Map intensity to feedback style
        let impactGenerator: UIImpactFeedbackGenerator
        if clampedIntensity > 0.75 {
            impactGenerator = UIImpactFeedbackGenerator(style: .heavy)
        } else if clampedIntensity > 0.5 {
            impactGenerator = UIImpactFeedbackGenerator(style: .medium)
        } else if clampedIntensity > 0.25 {
            impactGenerator = UIImpactFeedbackGenerator(style: .light)
        } else {
            impactGenerator = UIImpactFeedbackGenerator(style: .soft)
        }

        impactGenerator.prepare()
        impactGenerator.impactOccurred(intensity: clampedIntensity)
    }
    #endif

    // MARK: - Sync Support

    /// Update loaded conversations with refreshed data from storage
    /// Called after iCloud sync updates files
    @MainActor
    func updateLoadedConversations(_ updatedConversations: [Conversation]) {
        // Update conversations array with newest versions
        for (index, conversation) in conversations.enumerated() {
            if let updated = updatedConversations.first(where: { $0.id == conversation.id }),
               updated.lastModified > conversation.lastModified {
                conversations[index] = updated
            }
        }

        // Add any new conversations that we don't have locally
        let localIDs = Set(conversations.map { $0.id })
        let newConversations = updatedConversations.filter { !localIDs.contains($0.id) }
        conversations.append(contentsOf: newConversations)
    }

    /// Re-fetches a loaded chat's messages from the store — `getChat(for:)` only fetches
    /// once and caches the result, so nothing else picks up messages another device wrote
    /// while this chat is already open. Skips chats that are actively streaming a response,
    /// since that in-flight assistant message hasn't been saved yet and a wholesale reload
    /// would wipe it out from under the UI.
    @MainActor
    func refreshMessages(for id: UUID) {
        guard let chat = loadedChats[id], !chat.isGenerating else { return }
        guard let freshMessages = try? DatabaseManager.loadMessages(for: id) else { return }
        chat.messages = freshMessages
    }

    /// Refreshes every currently loaded chat — called when a remote (CloudKit) change
    /// notification fires, since we don't know in advance which open chat it touched.
    @MainActor
    func refreshLoadedMessages() {
        for id in loadedChats.keys {
            refreshMessages(for: id)
        }
    }
}
