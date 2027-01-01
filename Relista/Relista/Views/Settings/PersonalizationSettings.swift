//
//  PersonalizationSettings.swift
//  Relista
//
//  Created by Nicolas Helbig on 03.12.25.
//

import SwiftUI

struct PersonalizationSettings: View {
    @ObservedObject private var settings = SyncedSettings.shared
    #if os(macOS)
    @State private var showsMemories = false
    #endif

    var body: some View {
        Form {
            Section("Personal info") {
                TextField("Name", text: $settings.userName, prompt: Text("Name"))
                    .labelsHidden()
            }

            Section("Default instructions") {
                TextField("Default instructions", text: $settings.defaultInstructions, prompt: Text("Default instructions"), axis: .vertical)
                    .lineLimit(5...)
                    .labelsHidden()
            }
            
            Section("Default Model") {
                HStack {
                    ModelPicker(selectedModel: $settings.defaultModel)
                    VStack(alignment: .leading) {
                        Text("Temperature: " +  String(format: "%.2f", settings.temperature))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                        Slider(value: $settings.temperature, in: 0...1, step: 0.05)
                    }
                }
            }
            
            Section {
                #if os(macOS)
                LabeledContent("Memories") {
                    Text(settings.memories.count, format: .number)
                    Button("Edit…") { showsMemories = true }
                }
                #else
                NavigationLink(value: MemoriesRoute()) {
                    LabeledContent("Memories", value: settings.memories.count, format: .number)
                }
                #endif
            }
            
            Section("Modifications"){
                Toggle("Replace em-dashes with en-dashes", isOn: $settings.suppressEmDashes)
            }
        }
        .compatSoftScrollEdgeEffect(for: .all)
        .formStyle(.grouped)
        #if os(macOS)
        // A sheet rather than a pushed page: the Settings window puts a back button among
        // its tabs and loses track of the selected one.
        .sheet(isPresented: $showsMemories) {
            NavigationStack {
                memoriesPage
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsMemories = false }
                        }
                    }
            }
            .frame(width: 520, height: 560)
        }
        #else
        .navigationDestination(for: MemoriesRoute.self) { _ in memoriesPage }
        #endif
    }

    private var memoriesPage: some View {
        MemoriesPage(memories: { SyncedSettings.memories(for: nil) }) {
            SyncedSettings.changeMemories(for: nil, $0)
        }
    }
}

#Preview {
    PersonalizationSettings()
}
