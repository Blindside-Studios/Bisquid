//
//  PromptField.swift
//  Relista
//
//  Created by Nicolas Helbig on 02.11.25.
//

import SwiftUI

struct PromptField: View {
    @State var showModelPickerSheet = false
    @State var showModelPickerPopOver = false
    @Binding var conversationID: UUID
    @Bindable var draft: ChatDraft
    @Binding var selectedAgent: UUID?
    @Binding var selectedModel: String
#if os(macOS)
    @FocusState private var isTextFieldFocused: Bool
#endif
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.colorScheme) var colorScheme
    @State private var chatCache = ChatCache.shared
    @State private var placeHolder = ChatPlaceHolders.returnRandomString()
    
    @Binding var primaryAccentColor: Color
    @Binding var secondaryAccentColor: Color
    @Binding var editingMessage: Message?
    @Binding var pendingAttachments: [PendingAttachment]
    var inputFieldNamespace: Namespace.ID
#if os(iOS)
    @State private var textFieldFocusRequest: Bool = false
#endif
#if os(macOS)
    @State private var macPasteMonitor = MacOSPasteMonitor()
#endif
    
    @AppStorage("HapticFeedbackForMessageGeneration") private var vibrateOnTokensReceived: Bool = true
#if os(macOS)
    @AppStorage("AddPaddingToTypingBar") private var typingBarPaddingMacOS: Bool = true
    @AppStorage("chatFontSize") private var chatFontSize: Double = Font.defaultBodySize
#endif
    
    private var cornerRadius: Int{
#if os(macOS)
        typingBarPaddingMacOS ? 22 : 18
#else
        22
#endif
    }
    
    private var liquidGlassTint: Color{
        switch (colorScheme, draft.text.isEmpty) {
            // YOU CAN HAVE MULTIPLE PROPERTIES IN A SWITCH STATEMENT?! Absolute cinema
        case (.dark, true):  return Color.black.opacity(0)
        case (.dark, false): return Color.black.opacity(0.7)
        case (_, true):      return Color.black.opacity(0.1)
        case (_, false):     return Color.white.opacity(0.7)
        }
    }
    
    var body: some View {
#if os(macOS)
        let spacing: CGFloat = typingBarPaddingMacOS ? 16 : 12
#else
        let spacing: CGFloat = 16
#endif
        VStack(alignment: .leading, spacing: spacing) {
            if editingMessage != nil {
                HStack(spacing: 8) {
                    Text("Sending will restart the conversation from this message")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        withAnimation(.bouncy(duration: 0.3)) {
                            editingMessage = nil
                            draft.text.removeAll()
                            pendingAttachments = []
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
                Divider()
            }
            if !pendingAttachments.isEmpty {
                PendingImageStrip(pendingAttachments: $pendingAttachments)
                    .transition(.blurFade.combined(with: .opacity))
            }
            #if os(iOS)
            PasteAwareTextField(
                text: $draft.text,
                placeholder: $placeHolder,
                onSubmit: sendMessage,
                onImagePaste: { attachment in
                    withAnimation(.bouncy(duration: 0.3)) { pendingAttachments.append(attachment) }
                },
                focusRequest: $textFieldFocusRequest
            )
            .zIndex(1)
            //.blocksHorizontalSidebarGesture()
            #else
            ZStack(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text(placeHolder)
                        .font(.system(size: chatFontSize))
                        .padding(.leading, 4)
                        .foregroundStyle(.placeholder)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $draft.text)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: chatFontSize))
                    .frame(minHeight: 20, maxHeight: 220)
                    .padding(.horizontal, -2)
                    .fixedSize(horizontal: false, vertical: true)
                    .focused($isTextFieldFocused)
                    .blocksHorizontalSidebarGesture()
                    .onKeyPress(keys: [.return]) { keyPress in
                        if keyPress.modifiers.contains(.shift) {
                            return .ignored
                        }
                        sendMessage()
                        return .handled
                    }
            }
            #endif
            //.padding(spacing)
            CommandBar(isVertical: false, selectedModel: $selectedModel, selectedAgent: selectedAgent, conversationID: $conversationID, secondaryAccentColor: $secondaryAccentColor, pendingAttachments: $pendingAttachments, sendMessage: sendMessage, sendMessageAsSystem: sendMessageAsSystem, sendMessageAndDismissKeyboard: sendMessageAndDismissKeyboard, inputFieldNamespace: inputFieldNamespace)
                .padding(.top, 4)
        }
        .animation(.bouncy(duration: 0.3), value: pendingAttachments.isEmpty)
        .animation(.bouncy(duration: 0.3), value: editingMessage == nil)
        .padding(spacing)
        //.glassEffect(.clear.tint(liquidGlassTint).interactive(), in: .rect(cornerRadius: CGFloat(cornerRadius)))
        .compatGlassEffect(interactive: true, in: RoundedRectangle(cornerRadius: CGFloat(cornerRadius)))
        //.animation(.default, value: liquidGlassTint)
        //.shadow(color: primaryAccentColor.opacity(0.4), radius: 20)
        .padding(8)
        // Drag & drop: pass through the image framework so HEIC and any other
        // OS-decodable format is accepted and normalized to JPEG.
        .dropDestination(for: Data.self) { items, _ in
            let attachments = items.compactMap { normalizedAttachment(from: $0) }
            guard !attachments.isEmpty else { return false }
            withAnimation(.bouncy(duration: 0.3)) { pendingAttachments.append(contentsOf: attachments) }
            return true
        }
#if os(macOS)
        .onAppear {
            macPasteMonitor.start { attachment in
                withAnimation(.bouncy(duration: 0.3)) { pendingAttachments.append(attachment) }
            }
        }
        .onDisappear { macPasteMonitor.stop() }
#endif
        .onChange(of: selectedAgent, refreshPlaceHolder)
        .onChange(of: editingMessage) { _, newValue in
            guard let msg = newValue else { return }
            draft.text = msg.text
            let attachments = msg.attachmentLinks.compactMap { filename -> PendingAttachment? in
                guard let data = AttachmentManager.loadImage(filename: filename, for: conversationID) else { return nil }
                let ext = (filename as NSString).pathExtension.isEmpty ? "jpg" : (filename as NSString).pathExtension
                return PendingAttachment(data: data, fileExtension: ext)
            }
            withAnimation(.bouncy(duration: 0.3)) {
                pendingAttachments = attachments
            }
        }
#if os(macOS)
        .animation(.default, value: typingBarPaddingMacOS)
#elseif os(iOS)
        .matchedGeometryEffect(id: "inputField", in: inputFieldNamespace)
#endif
    }
    
    // MARK: - Image normalization helpers
    
    /// Decodes image data through the OS image framework (handles JPEG, PNG, GIF, WebP,
    /// HEIC, TIFF, BMP, etc.) and re-encodes to JPEG for consistent Pixtral compatibility.
    /// Returns nil if the data is not a recognized image format.
    private func normalizedAttachment(from data: Data) -> PendingAttachment? {
#if os(iOS)
        guard let ui = UIImage(data: data),
              let jpeg = ui.jpegData(compressionQuality: 0.9) else { return nil }
        return PendingAttachment(data: jpeg, fileExtension: "jpg")
#elseif os(macOS)
        guard let ns = NSImage(data: data) else { return nil }
        return normalizedAttachment(from: ns)
#endif
    }
    
#if os(macOS)
    private func normalizedAttachment(from ns: NSImage) -> PendingAttachment? {
        guard let tiff = ns.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                else { return nil }
        return PendingAttachment(data: jpeg, fileExtension: "jpg")
    }
#endif
    
    func sendMessageAndDismissKeyboard(){
        iOSdismissoftwareKeyboard()
        sendMessage()
    }
    
    func iOSdismissoftwareKeyboard(){
        // Dismiss software keyboard while keeping hardware keyboard functional
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        
        if vibrateOnTokensReceived {
            let feedbackGenerator = UINotificationFeedbackGenerator()
            feedbackGenerator.notificationOccurred(.success)
        }
        #endif
    }
    
    func sendMessage(){
        // this is disabled because we only support Mistral now
        /*let model = ModelList.getModelFromSlug(slug: selectedModel)
        var apiKey = ""

        switch model.provider {
        case .mistral:
            apiKey = KeychainHelper.shared.mistralAPIKey
        case .anthropic:
            apiKey = KeychainHelper.shared.claudeAPIKey
        default:
            return;
        }*/
        let apiKey = KeychainHelper.shared.mistralAPIKey
        
        let chat = chatCache.getChat(for: conversationID)
        if !chat.isGenerating {
            placeHolder = ChatPlaceHolders.returnAppropriatePlaceholder(agentUUID: selectedAgent)
            if (draft.text != ""){
                
                let input = draft.text
                draft.text = ""
                DispatchQueue.main.async {
                    // force render refresh to prevent a bug where the placeholder text isn't showing up and the blinking cursor disappears
                }
                
                // Capture and clear pending attachments before the async send
                let attachmentsToSend = pendingAttachments.map { ($0.data, $0.fileExtension) }
                pendingAttachments = []

                // If editing, truncate from the edited message onward before sending
                if let editing = editingMessage {
                    chatCache.truncateMessages(for: conversationID, from: editing.id)
                    editingMessage = nil
                }

                // Use ChatCache to send message and handle generation
                chatCache.sendMessage(
                    modelName: selectedModel,
                    agent: selectedAgent,
                    inputText: input,
                    to: conversationID,
                    apiKey: apiKey,
                    withHapticFeedback: vibrateOnTokensReceived,
                    tools: ToolRegistry.enabledTools(for: selectedAgent, conversationID: conversationID),
                    attachments: attachmentsToSend
                )
            }
        }
    }

    func sendMessageAsSystem(){
        let chat = chatCache.getChat(for: conversationID)
        if !chat.isGenerating{
            placeHolder = ChatPlaceHolders.returnAppropriatePlaceholder(agentUUID: selectedAgent)
            if (draft.text != ""){
                // Dismiss software keyboard while keeping hardware keyboard functional
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                
                if vibrateOnTokensReceived {
                    let feedbackGenerator = UINotificationFeedbackGenerator()
                    feedbackGenerator.notificationOccurred(.warning)
                }
                #endif
                let input = draft.text
                draft.text = ""
                DispatchQueue.main.async {
                }
                
                chatCache.sendMessageAsSystem(inputText: input, to: conversationID)
            }
        }
    }

    func refreshPlaceHolder(){
        placeHolder = ChatPlaceHolders.returnAppropriatePlaceholder(agentUUID: selectedAgent)
    }

}

class ChatPlaceHolders{
    public static func returnAppropriatePlaceholder(agentUUID: UUID?) -> String {
        if agentUUID == nil{
            return returnRandomString()
        }
        else{
            return "\(returnRandomVerb()) @\(AgentManager.getUIAgentName(fromUUID: agentUUID!))"
        }
    }
    
    static let placeHolders = [
        "Ask anything",
        "Type to chat",
        "Message the model",
        "Feel free to ask",
        "How can I help",
        "Thinking of something?",
        "Don't overthink it",
        "What's on your mind?",
        "Ready when you are",
        "What's up?",
        "Don't doom-scroll, talk to me",
        "Stuck? I could help",
        "If thou dost require aid… then speak plainly",
        "The next free AI is reserved for you",
        "Can I have message? UwU",
        "I don't bite, usually…",
        "Your move, genius",
        "Don't worry, I've seen worse",
        "Speak, mortal!",
        "Don't bore me, little worm",
        "Try me…",
        "Don't ask about r's in strawberry, please…",
        "Just an AI, don't fall in love…",
        "You sound great out of context",
        "Lay it on me",
        "We do what we must because we can",
        "Hey you, finally awake?",
        "Anyone can cook",
        "Ready, set, go",
    ]
    
    static let verbs = [
        "Message",
        "Talk to",
        "Work with",
        "Slack off with",
        "Chat with",
        "Huddle with",
        "Debate with",
        "Joke with",
        "Chill with",
        "Hang out with",
        "Entertain",
        "Employ",
        "Underpay",
        "Play with",
        "Rant to",
        "Plan with",
        "Overthink with",
        "Cook with",
        "Learn with",
        "Debug with",
        "Scare off",
        "Trust",
        "Join",
        "Butter up",
        "Count to 3 with",
        "Throw Ignifer with",
        "Test",
        "Explore with",
        "Hallucinate with",
        "Procrastinate with",
        "Procreate with",
        "Transform with",
        "Marvel at",
        "Survive with",
        "Report to",
        "Exercise with"
    ]
    
    public static func returnRandomString() -> String {
        return placeHolders.randomElement()!
    }
    
    public static func returnRandomVerb() -> String {
        return verbs.randomElement()!
    }
}

#Preview {
    //PromptField(conversation: .constant(Conversation(from: <#any Decoder#>)), draft.text: .constant(""))
}

// MARK: - First Responder Helper

#if os(iOS)
extension UIResponder {
    private static weak var _currentFirstResponder: UIResponder?

    static var currentFirstResponder: UIResponder? {
        _currentFirstResponder = nil
        UIApplication.shared.sendAction(#selector(findFirstResponder(_:)), to: nil, from: nil, for: nil)
        return _currentFirstResponder
    }

    @objc private func findFirstResponder(_ sender: Any) {
        UIResponder._currentFirstResponder = self
    }
}
#endif
