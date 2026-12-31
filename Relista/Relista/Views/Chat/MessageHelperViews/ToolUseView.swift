//
//  ToolUseView.swift
//  Relista
//
//  Created by Nicolas Helbig on 28.02.26.
//

import SwiftUI
import Textual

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
                Image(systemName: toolBlock.icon)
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
            .matchedTransitionSource(id: toolBlock.id, in: ToolUseTransition)
            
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
                .safeAreaBar(edge: .top, alignment: .leading){
                    Text(toolBlock.displayName)
                        .font(.title)
                        .padding()
                }
                .compatSoftScrollEdgeEffect()
                .navigationTitle(toolBlock.displayName)
                .navigationTransition(.zoom(sourceID: toolBlock.id, in: ToolUseTransition))
                .presentationDetents([.medium, .large])
            }
            #endif
        }
        .padding(.vertical, 1)
    }
}

private struct ToolUseContent: View {
    let toolBlock: ToolUseBlock

    var body: some View {
        ScrollView {
            StructuredText(markdown: toolBlock.result ?? "Waiting for results…")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }
}
