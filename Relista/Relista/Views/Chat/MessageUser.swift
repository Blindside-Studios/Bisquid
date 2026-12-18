//
//  MessageUser.swift
//  Relista
//
//  Created by Nicolas Helbig on 02.11.25.
//

import SwiftUI

struct MessageUser: View {
    let message: Message
    let availableWidth: CGFloat
    /// A binding instead of an onEdit closure, so SwiftUI can skip this row when nothing changed.
    @Binding var editingMessage: Message?
    let isLastMessage: Bool
    let isChatGenerating: Bool
    @State private var isExpanded: Bool = false
    @State private var naturalHeight: CGFloat = 0

    var primaryAccentColor: Color
    var secondaryAccentColor: Color

    @AppStorage("ShowUserMessageToolbars") private var showUserMessageToolbars: Bool = false
    @AppStorage("AnimateUserMessageBackdropOnGeneration") private var userMessageAnimation: Bool = true
    @AppStorage("EnableUIDebugControls") private var showDebugOptions: Bool = false
    
    private let collapsedHeight: CGFloat = 173
    private let fadeHeight: CGFloat = 75

    private var needsTruncation: Bool {
        naturalHeight > collapsedHeight
    }
    private var playAnimation: Bool{
        if userMessageAnimation{
            return isLastMessage && isChatGenerating
        } else {
            return false
        }
    }
    @State private var overrideAndPlayAnimation = false
    
    private var showExpandButton: Bool{
        needsTruncation && !isExpanded
    }
    
    var body: some View {
        VStack(spacing: 0){
            HStack(alignment: .top) {
                Spacer(minLength: availableWidth * 0.2)
                VStack(alignment: .trailing, spacing: 4){
                    if !message.attachmentLinks.isEmpty {
                        AttachmentThumbnailStrip(message: message)
                    }
                    Text(InlineMarkdown.attributed(message.text))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxHeight: isExpanded ? .infinity : collapsedHeight, alignment: .topLeading)
                        .foregroundStyle(message.role == .system ? Color.orange : Color.primary)
                        .mask(
                            LinearGradient(
                                stops: needsTruncation && !isExpanded ? [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: 1 - (fadeHeight / collapsedHeight)),
                                    .init(color: .clear, location: 1)
                                ] : [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .padding(.horizontal)
                        .padding(needsTruncation && !isExpanded ? .top : .vertical)
                        .compatGlassEffect(tint: primaryAccentColor.opacity(0.3), in: RoundedRectangle(cornerRadius: 25.0, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 25.0, style: .continuous))
                        .overlay(alignment: .bottom) {
                            HStack{
                                Spacer()
                                if showExpandButton {
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 26, height: 26)
                                        .background(.regularMaterial, in: .circle)
                                        .allowsHitTesting(false)
                                        .padding(.bottom, 12)
                                        .padding(.trailing, 12)
                                        .transition(.offset(y: 100).combined(with: .opacity))
                                }
                            }
                            .animation(.bouncy(duration: 0.3, extraBounce: 0.05), value: showExpandButton)
                        }
                        .background(
                            Text(InlineMarkdown.attributed(message.text))
                                .foregroundStyle(.clear)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal)
                                .onGeometryChange(for: CGFloat.self) { proxy in
                                    proxy.size.height
                                } action: { newHeight in
                                    naturalHeight = newHeight
                                }
                        )
                    
                        .background{
                            if playAnimation || overrideAndPlayAnimation{
                                UserMessageGenerationEffect(message: message.text, primaryColor: primaryAccentColor, secondaryColor: secondaryAccentColor)
                                    .padding(-40)
                                    .ignoresSafeArea()
                            }
                        }
                        .animation(.default.speed(0.3), value: playAnimation)

                        .onTapGesture(){
                            if needsTruncation{
                                withAnimation(.bouncy(duration: 0.3, extraBounce: 0.05)) {
                                    isExpanded.toggle()
                                }
                            }
                        }
                        .contextMenu{
                            Button {
                                #if os(macOS)
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(message.text, forType: .string)
                                #else
                                UIPasteboard.general.string = message.text
                                #endif
                            } label: {
                                Label("Copy", systemImage: "doc.on.doc")
                            }
                            Button {
                                editingMessage = message
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            if showDebugOptions{
                                Button{
                                    overrideAndPlayAnimation.toggle()
                                } label: {
                                    Label("Force animation", systemImage: "livephoto.play")
                                }
                            }
                        }
                    
                    if showUserMessageToolbars{
                        HStack(spacing: 8){
                            if needsTruncation {
                                Button{
                                    withAnimation(.bouncy(duration: 0.3, extraBounce: 0.05)) {
                                        isExpanded.toggle()
                                    }
                                } label: {
                                    HStack{
                                        Label("Expand/collapse full message", systemImage: "chevron.down")
                                            .rotationEffect(isExpanded ? Angle(degrees: -180) : Angle(degrees: 0))
                                        //.animation(.bouncy(duration: 0.3, extraBounce: 0.05), value: isExpanded)
                                    }
                                }
                                .contentShape(Rectangle())
                                .buttonStyle(.plain)
                                .labelStyle(.iconOnly)
                                .backgroundStyle(.clear)
                            }
                            
                            Button {
                                #if os(macOS)
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(message.text, forType: .string)
                                #else
                                UIPasteboard.general.string = message.text
                                #endif
                            } label: {
                                Label("Copy", systemImage: "doc.on.doc")
                                    .contentShape(Rectangle())
                                    .scaleEffect(0.8)
                            }
                            .buttonStyle(.plain)
                            .labelStyle(.iconOnly)
                        }
                        .opacity(0.5)
                        .padding(.horizontal)
                    }

                    /*if showDebugOptions {
                        Text("h=\(Int(naturalHeight)) cap=\(Int(collapsedHeight)) trunc=\(needsTruncation) exp=\(isExpanded)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.red)
                            .padding(.horizontal)
                    }*/
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
            
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Attachment thumbnails

private struct AttachmentThumbnailStrip: View {
    let message: Message

    var body: some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(message.attachmentLinks, id: \.self) { filename in
                        let url = AttachmentManager.imageURL(filename: filename, for: message.conversationID)
                        AttachmentThumb(url: url)
                            .frame(width: 128, height: 128)
                            .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
                            .padding(.horizontal, 4)
                            .quickLookOnTap { url }
                    }
                }
                .padding(.horizontal, 2)
                .padding(.top, 2)
                .frame(minWidth: geo.size.width, alignment: .trailing)
            }
        }
        .frame(height: 136)
    }
}

private struct AttachmentThumb: View {
    let url: URL
    @State private var image: Image? = nil

    var body: some View {
        Group {
            if let image {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                Color.secondary.opacity(0.2)
                    .overlay(
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    )
            }
        }
        .task {
            image = await loadImage(from: url)
        }
    }

    private func loadImage(from url: URL) async -> Image? {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            #if os(iOS)
            guard let ui = UIImage(data: data) else { return nil }
            return Image(uiImage: ui)
            #elseif os(macOS)
            guard let ns = NSImage(data: data) else { return nil }
            return Image(nsImage: ns)
            #endif
        }.value
    }
}

#Preview {
    //MessageUser(messageText: "Assistant message", availableWidth: 200)
}
