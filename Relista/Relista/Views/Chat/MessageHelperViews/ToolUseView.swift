//
//  ToolUseView.swift
//  Relista
//
//  Created by Nicolas Helbig on 28.02.26.
//

import SwiftUI
import MarkdownUI

struct ToolUseView: View {
    let toolBlock: ToolUseBlock

    @Namespace private var ToolUseTransition
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @State private var showPopover: Bool = false
    @State private var showSheet: Bool = false

    private var isWebSearch: Bool { toolBlock.toolName == "web_search" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: toolBlock.icon.compatSymbol)
                    .imageScale(.small)
                Text(toolBlock.displayName)
                    .fontWeight(.medium)
                Text("\(toolBlock.inputSummary)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if toolBlock.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                }
            }
            .opacity(0.7)
            .animation(.default, value: toolBlock.isLoading)
            .animation(.default, value: showPopover)
            .animation(.default, value: showSheet)
            .compatZoomSource(id: toolBlock.id, in: ToolUseTransition)
            
            .padding(8)
            .contentShape(Rectangle())
            #if os(iOS)
            .hoverEffect(.highlight)
            #endif
            .padding(.vertical, -4)
            .padding(.horizontal, -8)
            
            .onTapGesture {
                if horizontalSizeClass == .compact && isWebSearch { showSheet = true }
                else { showPopover.toggle() }
            }
            .popover(isPresented: $showPopover) {
                ToolUseContent(toolBlock: toolBlock)
                    .frame(width: 300, height: 400)
                    .presentationCompactAdaptation(.popover)
            }
            #if os(iOS)
            .sheet(isPresented: $showSheet) {
                ScrollView(.vertical){
                    ToolUseContent(toolBlock: toolBlock)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                }
                .toolHeaderBar {
                    Text(toolBlock.displayName)
                        .font(.title)
                        .padding()
                }
                .compatSoftScrollEdgeEffect()
                .navigationTitle(toolBlock.displayName)
                .compatZoomTransition(sourceID: toolBlock.id, in: ToolUseTransition)
                .presentationDetents([.medium, .large])
            }
            #endif
        }
        .padding(.vertical, 1)
    }
}

#if os(iOS)
private extension View {
    /// Uses the real `safeAreaBar` on iOS 26+, unlike `compatSafeAreaBar`, to keep the blur behind the title.
    @ViewBuilder
    func toolHeaderBar(@ViewBuilder content: () -> some View) -> some View {
        if #available(iOS 26.0, *) {
            self.safeAreaBar(edge: .top, alignment: .leading, content: content)
        } else {
            self.safeAreaInset(edge: .top, alignment: .leading) {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
            }
        }
    }
}
#endif

private struct ToolUseContent: View {
    let toolBlock: ToolUseBlock

    var body: some View {
        ScrollView {
            Markdown(toolBlock.result ?? "Waiting for results…")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }
}
