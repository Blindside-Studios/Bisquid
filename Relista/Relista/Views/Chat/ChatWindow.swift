//
//  ChatWindow.swift
//  Relista
//
//  Created by Nicolas Helbig on 02.11.25.
//

import SwiftUI

struct ChatWindow: View {
    @Binding var conversationID: UUID
    let draft: ChatDraft
    @Binding var selectedAgent: UUID?
    @Binding var selectedModel: String
    @Binding var editingMessage: Message?
    @Binding var pendingAttachments: [PendingAttachment]
    @Binding var useInkingInput: Bool
    
    
    @State private var chatCache = ChatCache.shared

    @AppStorage("chatFontSize") private var chatFontSize: Double = Font.defaultBodySize

    @State private var scrollWithAnimation = true
    @State private var primaryAccentColor: Color = .clear
    @State private var secondaryAccentColor: Color = .primary
    /// Not observed: written on every scroll frame, must never trigger a body re-run.
    @State private var scrollTracker = ChatScrollTracker()
    /// Container height ignoring the keyboard. The tail spacer is sized from this so bringing
    /// up the keyboard doesn't shrink the content and make the scroll view clamp.
    @State private var keyboardIndependentHeight: CGFloat = 0

    private static let contentSpace = "chatContent"

    /// Persists the scroll position so it survives ChatWindow rebuilds
    /// (e.g., when UnifiedSplitView swaps view trees on iPad rotation).
    /// lastTopMessageID is @ObservationIgnored, so this never re-renders.
    private func saveTopMessage(atOffset visibleTop: CGFloat) {
        if let top = scrollTracker.topMessageID(atOffset: visibleTop),
           chatCache.lastTopMessageID[conversationID] != top {
            chatCache.lastTopMessageID[conversationID] = top
        }
    }

    private func contentMaxWidth(for width: CGFloat) -> CGFloat {
        740 + max(0, (chatFontSize - 13) / (24 - 13)) * (width - 740)
    }

    @ViewBuilder
    private func messageRow(_ message: Message, geo: GeometryProxy, lastMessageID: UUID?, lastUserMessageID: UUID?, isGenerating: Bool, tailHeight: CGFloat) -> some View {
        if message.role == .assistant {
            MessageModel(message: message, isUsingPencilView: useInkingInput)
                .frame(minHeight: message.id == lastMessageID ? tailHeight * 0.8 : 0, alignment: .top)
        } else if message.role == .user || message.role == .system {
            let isLastUser = message.id == lastUserMessageID
            MessageUser(message: message, availableWidth: geo.size.width, editingMessage: $editingMessage, isLastMessage: isLastUser, isChatGenerating: isLastUser && isGenerating, primaryAccentColor: primaryAccentColor, secondaryAccentColor: secondaryAccentColor)
                .frame(minHeight: message.id == lastMessageID ? tailHeight : 0)
        }
    }

    var body: some View {
        ZStack{
            GeometryReader { geo in
                // Access chat directly from cache - it's loaded in .task
                if let chat = chatCache.loadedChats[conversationID] {
                    let sortedMessages = chat.messages.sorted { $0.timeStamp < $1.timeStamp }
                    // Computed once per pass instead of once per row
                    let lastMessageID = sortedMessages.last?.id
                    let lastUserMessageID = sortedMessages.last(where: { $0.role == .user })?.id
                    let isGenerating = chat.isGenerating
                    let tailHeight = keyboardIndependentHeight > 0 ? keyboardIndependentHeight : geo.size.height
                    ScrollViewReader { proxy in
                        ScrollView(.vertical){
                            Group{
                                if useInkingInput{
                                    if let lastMessage = sortedMessages.last{
                                        if lastMessage.role == .assistant{
                                            MessageModel(message: lastMessage, isUsingPencilView: useInkingInput)
                                        }
                                    }
                                } else {
                                    VStack {
                                        ForEach(sortedMessages){ message in
                                            messageRow(message, geo: geo, lastMessageID: lastMessageID, lastUserMessageID: lastUserMessageID, isGenerating: isGenerating, tailHeight: tailHeight)
                                            .id(message.id)
                                            // Fires on layout changes only: the frame is in content
                                            // coordinates, which don't move when scrolling.
                                            .onGeometryChange(for: CGFloat.self) { proxy in
                                                proxy.frame(in: .named(Self.contentSpace)).minY
                                            } action: { minY in
                                                scrollTracker.rowMinY[message.id] = minY
                                            }
                                            .onDisappear {
                                                scrollTracker.rowMinY[message.id] = nil
                                            }
                                        }
                                    }
                                }
                            }
                            //.padding(.top, 8)
                            .environment(\.font, .system(size: chatFontSize))
                            // to center-align
                            .frame(maxWidth: .infinity)
                            .frame(maxWidth: contentMaxWidth(for: geo.size.width))
                            .frame(maxWidth: .infinity)
                            .coordinateSpace(.named(Self.contentSpace))
                            .legacyScrollOffsetReader(action: saveTopMessage)
                        }
                        .compatSoftScrollEdgeEffect(for: .all)
                        .onScrollOffsetChange(action: saveTopMessage)
                        .scrollDismissesKeyboard(.interactively)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded {
                            #if os(iOS)
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            #endif
                        })
                        .compatSafeAreaBar(edge: useInkingInput ? .top : .bottom, spacing: 0){
                            InputUI(conversationID: $conversationID, draft: draft, selectedAgent: $selectedAgent, selectedModel: $selectedModel, primaryAccentColor: $primaryAccentColor, secondaryAccentColor: $secondaryAccentColor, editingMessage: $editingMessage, pendingAttachments: $pendingAttachments, useInkingInput: $useInkingInput)
                        }
                        .animation(.bouncy(duration: 0.6, extraBounce: 0), value: useInkingInput)
                        .onChange(of: conversationID) { _, _ in
                            // scroll to last user/system message when switching conversations
                            if let lastUserMessage = chat.messages.sorted(by: { $0.timeStamp < $1.timeStamp }).last(where: { $0.role == .user || $0.role == .system }) {
                                proxy.scrollTo(lastUserMessage.id, anchor: .top)
                            }
                        }
                        .onChange(of: chat.messages.last?.id) { _, newLastMessageID in
                            guard let lastMessage = chat.messages.last,
                                  lastMessage.role == .user || lastMessage.role == .system else {
                                return
                            }
                            withAnimation(.easeInOut(duration: scrollWithAnimation ? 0.35 : 0)) {
                                proxy.scrollTo(newLastMessageID, anchor: .top)
                            }
                        }
                        .onAppear {
                            // Restore scroll position if we have one saved for this conversation.
                            // One-shot scroll, not a live scrollPosition binding: the binding kept
                            // re-snapping to its message whenever the keyboard resized the view.
                            if let saved = chatCache.lastTopMessageID[conversationID] {
                                proxy.scrollTo(saved, anchor: .top)
                            }
                        }
                    }
                } else {
                    // Chat loading or not found
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background {
            // Measures the container height including the area under the keyboard
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    keyboardIndependentHeight = height
                }
                .ignoresSafeArea(.keyboard)
        }
        .background{
            ChatBackground(selectedAgent: $selectedAgent, selectedChat: $conversationID, primaryAccentColor: $primaryAccentColor, secondaryAccentColor: $secondaryAccentColor)
                //.ignoresSafeArea(edges: .top)
                //.ignoresSafeArea()
        }
        .task(id: conversationID) {
            // Load the chat when the view appears or conversation changes
            _ = chatCache.getChat(for: conversationID)
        }
        #if os(iOS)
        .onAppear(){
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                scene.title = chatCache.getConversation(for: conversationID)?.title ?? "New chat"
            }
        }
        .onChange(of: chatCache.getConversation(for: conversationID)?.title, initial: true) { _, title in
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                scene.title = title ?? "New chat"
            }
        }
        #endif
        .navigationTitle(chatCache.getConversation(for: conversationID)?.title ?? "New Chat")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
    
    //func chatChanged(){
    //    scrollWithAnimation = false
    //}
    //
    //func textChanged(){
    //    scrollWithAnimation = true
    //}
}

#Preview {
    //ChatWindow(conversation: Conversation(from: <#any Decoder#>))
}

nonisolated private let legacyScrollSpace = "chatScrollView"

private extension View {
    /// Reports how far the content is scrolled past the top safe area. Before iOS 18 the scroll view
    /// can't report this itself, so `legacyScrollOffsetReader` on its content does it instead.
    @ViewBuilder
    func onScrollOffsetChange(action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                action(offset)
            }
        } else {
            self.coordinateSpace(.named(legacyScrollSpace))
        }
    }

    /// Goes on the scroll content, paired with `onScrollOffsetChange`. No-op on iOS 18 and later.
    @ViewBuilder
    func legacyScrollOffsetReader(action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            self
        } else {
            self.onGeometryChange(for: CGFloat.self) { proxy in
                -proxy.frame(in: .named(legacyScrollSpace)).minY
            } action: { offset in
                action(offset)
            }
        }
    }
}

/// Where each message row sits in the scroll content, so the topmost visible message can be
/// found from the scroll offset. Plain class, deliberately not observed.
final class ChatScrollTracker {
    var rowMinY: [UUID: CGFloat] = [:]

    func topMessageID(atOffset offset: CGFloat) -> UUID? {
        var best: (id: UUID, minY: CGFloat)?
        for (id, minY) in rowMinY where minY <= offset + 1 {
            if best == nil || minY > best!.minY { best = (id, minY) }
        }
        return best?.id ?? rowMinY.min(by: { $0.value < $1.value })?.key
    }
}

