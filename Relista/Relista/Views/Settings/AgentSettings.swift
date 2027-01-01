//
//  AgentSettings.swift
//  Relista
//
//  Created by Nicolas Helbig on 20.11.25.
//

import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Color Extension for Hex Conversion
extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0

        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }

        let length = hexSanitized.count
        let r, g, b, a: Double

        if length == 6 {
            r = Double((rgb & 0xFF0000) >> 16) / 255.0
            g = Double((rgb & 0x00FF00) >> 8) / 255.0
            b = Double(rgb & 0x0000FF) / 255.0
            a = 1.0
        } else if length == 8 {
            r = Double((rgb & 0xFF000000) >> 24) / 255.0
            g = Double((rgb & 0x00FF0000) >> 16) / 255.0
            b = Double((rgb & 0x0000FF00) >> 8) / 255.0
            a = Double(rgb & 0x000000FF) / 255.0
        } else {
            return nil
        }

        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    func toHex() -> String? {
        guard let components = self.cgColor?.components, components.count >= 3 else {
            return nil
        }

        let r = Float(components[0])
        let g = Float(components[1])
        let b = Float(components[2])
        let a = components.count >= 4 ? Float(components[3]) : 1.0

        if a < 1.0 {
            return String(format: "#%02lX%02lX%02lX%02lX",
                         lroundf(r * 255),
                         lroundf(g * 255),
                         lroundf(b * 255),
                         lroundf(a * 255))
        } else {
            return String(format: "#%02lX%02lX%02lX",
                         lroundf(r * 255),
                         lroundf(g * 255),
                         lroundf(b * 255))
        }
    }

    static var platformGroupedBackground: Color {
        #if os(iOS)
        Color(.systemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var platformSecondaryGroupedBackground: Color {
        #if os(iOS)
        Color(.secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }
}

enum AgentEditorLaunch: Hashable, Codable {
    case create(token: UUID)
    case edit(UUID)
}

struct AgentSettings: View {
    @StateObject private var manager = AgentManager.shared

    // Shared by key with ContentView, which presents the actual create/edit sheets
    // — see the comment there for why the presentation itself doesn't happen here.
    @SceneStorage("agents.showCreateSheet") private var showCreateSheet = false
    @SceneStorage("agents.editingAgentID") private var editingAgentID: String = ""

    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @Environment(\.horizontalSizeClass) private var sizeClass

    @ScaledMetric(relativeTo: .largeTitle) var size = 20
    
    var columns: [GridItem] {
        [GridItem(.adaptive(minimum: sizeClass == .compact ? 100 : 180))]
    }

    var body: some View {
        Group {
            if manager.customAgents.isEmpty {
                ContentUnavailableView(
                    "No Squidlets Yet",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Create your first Squidlet to get started.")
                )
            } else {
                ScrollView{
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(manager.customAgents/*.filter {$0.shownInSidebar}*/) { agent in
                            VStack (alignment: .center) {
                                HStack{
                                    Spacer()
                                    AgentManager.getAgentImage(fromUUID: agent.id)
                                        .frame(width: 60, height: 60)
                                        .padding(.vertical, 8)
                                        .padding(.top, 8)
                                    Spacer()
                                }
                                
                                Spacer()
                                Group{
                                    Text(agent.name)
                                        .font(.headline)
                                        .padding(.bottom, 4)
                                    Text(agent.agentDescription)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .multilineTextAlignment(.center)
                                Spacer()
                            }
                            .padding()
                            .background{
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(.thinMaterial)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                openEditor(for: .edit(agent.id))
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    // Use new deleteAgent() API for proper sync
                                    try? AgentManager.shared.deleteAgent(agent.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                        .onDelete(perform: deleteAgents)
                        .onMove(perform: moveAgents)
                    }
                    .padding(16)
                }
                .compatSoftScrollEdgeEffect(for: .all)
            }

        }
        .background{
            AppBackground()
                .ignoresSafeArea()
        }
        #if os(ioS)
        .onAppear(){
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                scene.title = "Squidlets"
            }
        }
        #endif
        .navigationTitle("Squidlets")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
        .toolbar(){
            ToolbarItemGroup(placement: .primaryAction) {
                Button("New Squidlet", systemImage: "person.badge.plus"){
                    openEditor(for: .create(token: UUID()))
                }
                //.buttonStyle(.glass)
                //.labelStyle(.iconOnly)
            }
        }
        #else
        .compatSafeAreaBar(edge: .bottom) {
            HStack(spacing: 8) {
                Button {
                    openEditor(for: .create(token: UUID()))
                } label: {
                    Label("New Squidlet", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(16)
        }
        #endif
    }

    private func openEditor(for launch: AgentEditorLaunch) {
        #if os(macOS)
        openWindow(id: "agentEditor", value: launch)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            NSApp.activate(ignoringOtherApps: true)
        }
        #else
        switch launch {
        case .create:
            showCreateSheet = true
        case .edit(let id):
            editingAgentID = id.uuidString
        }
        #endif
    }
    
    private func deleteAgents(at offsets: IndexSet) {
        // Use new deleteAgent() API for each agent
        for index in offsets {
            let agentID = manager.customAgents[index].id
            try? AgentManager.shared.deleteAgent(agentID)
        }
    }
    
    private func moveAgents(from source: IndexSet, to destination: Int) {
        manager.customAgents.move(fromOffsets: source, toOffset: destination)
        try? AgentManager.shared.saveToDisk()
    }
}

struct AgentEditorView: View {
    enum Mode: Equatable {
        case create
        case edit(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) var sizeClass

    let mode: Mode
    @State private var model: AgentEditorModel
    @SceneStorage private var draftJSON: String
    @State private var hasRestoredDraft = false
    @State private var isFinished = false
    @State private var isPromptOverflowing = false
    @Environment(\.scenePhase) private var scenePhase

    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @State private var promptWindowID = UUID()
    #else
    @State private var showsLargePrompt = false
    #endif

    init(agent: Agent) {
        self.mode = .edit(agent.id)
        _model = State(initialValue: AgentEditorModel(draft: AgentDraft(agent: agent)))
        _draftJSON = SceneStorage(wrappedValue: "", "agentEditor.edit.\(agent.id.uuidString)")
    }

    init() {
        self.mode = .create
        _model = State(initialValue: AgentEditorModel(draft: AgentDraft(fields: .init(
            name: "",
            agentDescription: "",
            icon: AgentManager.availableImages.randomElement()!,
            model: SyncedSettings.shared.defaultModel,
            systemPrompt: "",
            temperature: SyncedSettings.shared.temperature,
            shownInSidebar: true,
            primaryAccentColor: nil,
            secondaryAccentColor: nil
        ))))
        _draftJSON = SceneStorage(wrappedValue: "", "agentEditor.create")
    }

    /// The Squidlet's current memories with the unsaved edits on top, so ones it saves while
    /// the editor is open show up here too.
    private var memories: [String] {
        var saved: [String] = []
        if case .edit(let id) = mode { saved = SyncedSettings.memories(for: id) }
        return saved.applying(model.draft.memoryChanges)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section{
                    if sizeClass == .regular {
                        HStack(spacing: 16) {
                            header
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } else {
                        VStack(spacing: 16) {
                            header
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }

                Section("Model") {
                    HStack {
                        ModelPicker(selectedModel: $model.draft.fields.model)
                        VStack(alignment: .leading) {
                            Text("Temperature: " +  String(format: "%.2f", model.draft.fields.temperature))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                            Slider(value: $model.draft.fields.temperature, in: 0...1, step: 0.05)
                        }
                    }
                }

                Section {
                    CappedPromptField(
                        text: $model.draft.fields.systemPrompt,
                        placeholder: "Tell your Squidlet how to respond",
                        isOverflowing: $isPromptOverflowing
                    )
                } header: {
                    HStack {
                        Text("System Prompt")
                        Spacer()
                        if isPromptOverflowing {
                            Button("Enlarge", systemImage: "arrow.up.left.and.arrow.down.right", action: enlargePrompt)
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help("Edit in a larger view")
                        }
                    }
                }

                Section {
                    NavigationLink(value: MemoriesRoute()) {
                        LabeledContent("Memories", value: memories.count, format: .number)
                    }
                }
            }
            .compatSoftScrollEdgeEffect(for: .all)
            .formStyle(.grouped)
            .navigationTitle(model.draft.fields.name.isEmpty ? "New Squidlet" : model.draft.fields.name)
            .navigationDestination(for: MemoriesRoute.self) { _ in
                // Held in the draft until the Squidlet itself is saved
                MemoriesPage(memories: { memories }) { model.draft.memoryChanges.append($0) }
            }
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { cancel() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() }
                        .disabled(model.draft.fields.name.isEmpty)
                }
            }
            .sheet(isPresented: $showsLargePrompt) { largePrompt }
            #else
            .compatSafeAreaBar(edge: .bottom) {
                HStack {
                    compatCancelButton { cancel() }
                    Spacer()
                    // Command-Return, because Return adds a line to the system prompt
                    compatConfirmButton { save() }
                        .disabled(model.draft.fields.name.isEmpty)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            #endif
        }
        .task(id: model.draft) {
            if !hasRestoredDraft {
                hasRestoredDraft = true
                if let data = draftJSON.data(using: .utf8),
                   let restored = try? JSONDecoder().decode(AgentDraft.self, from: data) {
                    model.draft = restored
                }
                return
            }
            // Wait for a pause in typing instead of encoding everything on each keystroke
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { persistDraft() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && hasRestoredDraft { persistDraft() }
        }
        #if os(macOS)
        .onDisappear { TextWindowSessions.shared.end(promptWindowID) }
        #endif
    }

    @ViewBuilder
    private var header: some View {
        AgentHeader(name: $model.draft.fields.name, description: $model.draft.fields.agentDescription, icon: $model.draft.fields.icon, isPinned: $model.draft.fields.shownInSidebar)
        AgentColorPicker(primaryHex: $model.draft.fields.primaryAccentColor, secondaryHex: $model.draft.fields.secondaryAccentColor)
    }

    private func enlargePrompt() {
        #if os(macOS)
        // Edits the draft directly, so there is only ever one version of the text
        let model = model
        let name = model.draft.fields.name
        TextWindowSessions.shared.begin(TextWindowSession(
            id: promptWindowID,
            title: name.isEmpty ? "System Prompt" : "System Prompt – \(name)",
            editing: Binding(
                get: { model.draft.fields.systemPrompt },
                set: { model.draft.fields.systemPrompt = $0 }
            )
        ))
        openWindow(id: TextWindowSessions.windowID, value: promptWindowID)
        #else
        showsLargePrompt = true
        #endif
    }

    #if os(iOS)
    private var largePrompt: some View {
        NavigationStack {
            TextEditor(text: $model.draft.fields.systemPrompt)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .navigationTitle("System Prompt")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { showsLargePrompt = false }
                    }
                }
        }
        .presentationSizing(.page)
    }
    #endif

    private func persistDraft() {
        guard !isFinished,
              let data = try? JSONEncoder().encode(model.draft),
              let json = String(data: data, encoding: .utf8) else { return }
        draftJSON = json
    }

    private func save() {
        switch mode {
        case .create:
            try? AgentManager.shared.createAgent(model.draft.makeAgent())
        case .edit(let id):
            try? AgentManager.shared.updateAgent(id) { model.draft.apply(to: $0) }
        }
        finish()
    }

    private func cancel() {
        finish()
    }

    private func finish() {
        isFinished = true
        draftJSON = ""
        dismiss()
    }
}

#if os(macOS)
struct AgentEditorWindowContent: View {
    let launch: AgentEditorLaunch
    @ObservedObject private var manager = AgentManager.shared

    var body: some View {
        content
            .environment(\.horizontalSizeClass, .compact)
    }

    @ViewBuilder
    private var content: some View {
        switch launch {
        case .create:
            AgentEditorView()
        case .edit(let id):
            if let agent = manager.customAgents.first(where: { $0.id == id }) {
                AgentEditorView(agent: agent)
            } else {
                ContentUnavailableView(
                    "Squidlet Not Found",
                    systemImage: "questionmark.circle",
                    description: Text("This Squidlet may have been deleted.")
                )
            }
        }
    }
}
#endif

struct AgentHeader: View{
    @Binding var name: String
    @Binding var description: String
    @Binding var icon: String
    @Binding var isPinned: Bool
    @Environment(\.horizontalSizeClass) var sizeClass
    
    private enum Field: Hashable { case name, description }
    @FocusState private var focusedField: Field?

    var body: some View{
        VStack{
            HStack{
                //TextField("Icon (Emoji)", text: $icon)
                Menu {
                    ForEach(AgentManager.availableImages, id: \.self) { image in
                        let displayText = image.replacingOccurrences(of: "Republique", with: "République").replacingOccurrences(of: "_", with: " ")
                        Button {
                            icon = image
                        } label: {
                            HStack{
                                if icon == image {
                                    Image(systemName: "checkmark")
                                }
                                #if os(iOS)
                                Image("AgentIcons/\(image)")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 20, height: 20)
                                    .font(.title)
                                #endif
                                Text(displayText)
                            }
                        }
                    }
                } label: {
                    Image("AgentIcons/\(icon)")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 92, height: 92)
                        .contentShape(Rectangle())
                        .font(.system(size: 72))
                        .padding(.horizontal, 16)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .labelStyle(.titleAndIcon)
                
                /*Image("AgentIcons/\(icon)")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 92, height: 92)
                    .contentShape(Rectangle())
                    .font(.system(size: 72))
                    .gesture(TapGesture().onEnded {
                        self.showingImagePicker.toggle()
                    })
                    .padding(.horizontal, 16)
                    .popover(isPresented: $showingImagePicker) {
                        List(AgentManager.availableImages, id: \.self) { image in
                            VStack(alignment: .center){
                                Image("AgentIcons/\(image)")
                                    .scaledToFit()
                                    .frame(height: 20, width: 20)
                                    .font(.title)
                                Text(image == "Republique" ? "République" : image)
                                    .onTapGesture {
                                        icon = image
                                    }
                            }
                        }
                        .frame(width: 200, height: 300)
                    }*/

                VStack{
                    Text("Hello")
                        .bold()
                        .font(.largeTitle)
                    Text("My Name is")
                    TextField("Squiddy", text: $name)
                        .bold()
                        .lineLimit(1)
                        .labelsHidden()
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.plain)
                        .font(.title2)
                        .focused($focusedField, equals: .name)
                        .padding(8)
                        .background{
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.platformGroupedBackground)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { focusedField = .name }
                }
            }

            Divider()

            TextField("Your friendly AI who doesn't ink", text: $description)
                .opacity(0.7)
                .lineLimit(1)
                .labelsHidden()
                .multilineTextAlignment(.center)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($focusedField, equals: .description)
                .padding(8)
                .background{
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.platformGroupedBackground)
                }
                .contentShape(Rectangle())
                .onTapGesture { focusedField = .description }
        }
        .overlay{
            HStack(spacing:0){
                Spacer()
                VStack(spacing:0){
                    Button{
                        isPinned.toggle()
                    } label: {
                        Label("Pin to sidebar", systemImage: isPinned ? "pin.fill" : "pin")
                            .rotationEffect(.degrees(30))
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .buttonStyle(.plain)
                    .padding(4)
                    #if os(iOS)
                    .padding(8)
                    .contentShape(Circle())
                    .hoverEffect(.highlight)
                    .padding(-8)
                    #else
                    .contentShape(Circle())
                    #endif
                    Spacer()
                }
            }
        }
        .padding(8)
        .background{
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.platformSecondaryGroupedBackground)
        }
        .frame(maxWidth: sizeClass == .compact ? 500 : 350)
    }
}

struct AgentColorPreset: Identifiable, Hashable {
    let name: String
    let primaryHex: String?
    let secondaryHex: String?
    var id: String { name }

    var primaryColor: Color? {
        guard let primaryHex else { return nil }
        return Color(hex: primaryHex)
    }

    var secondaryColor: Color? {
        guard let secondaryHex else { return nil }
        return Color(hex: secondaryHex)
    }

    static let presets: [AgentColorPreset] = [
        .init(name: "Simply Bisquid",   primaryHex: nil,       secondaryHex: nil),
        .init(name: "Deepsea Violets",  primaryHex: "#0056D6", secondaryHex: "#61187C"),
        .init(name: "Split Fantasy",    primaryHex: "#669D34", secondaryHex: "#016E8F"),
        .init(name: "Timeless Love",    primaryHex: "#D30011", secondaryHex: "#C31B78"),
        .init(name: "Mechanical Poet",  primaryHex: "#91783F", secondaryHex: "#CC7C5E"),
        .init(name: "Cool Profession",  primaryHex: "#74A7FF", secondaryHex: "#858585")
    ]
}

struct AgentColorPicker: View {
    @Binding var primaryHex: String?
    @Binding var secondaryHex: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(AgentColorPreset.presets) { preset in
                    
                    let isSelected = normalized(preset.primaryHex) == normalized(primaryHex)
                                  && normalized(preset.secondaryHex) == normalized(secondaryHex)
                    
                    Button {
                        primaryHex = preset.primaryHex
                        secondaryHex = preset.secondaryHex
                    } label: {
                        VStack(spacing: 0){
                            ZStack{
                                Rectangle()
                                    .fill(.gray.opacity(0.0001))
                                VStack{
                                    HStack{
                                        Spacer()
                                            .frame(width: 15)
                                        Text("Example request")
                                            .font(.caption)
                                            .redacted(reason: .placeholder)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .compatGlassEffect(tint: (preset.primaryColor ?? Color.clear).opacity(0.3), in: RoundedRectangle(cornerRadius: 8.0, style: .continuous))
                                    }
                                    ZStack{
                                        HStack{
                                            Text("This is text from the model lmao")
                                                .font(.caption)
                                                .redacted(reason: .placeholder)
                                                .multilineTextAlignment(.leading)
                                            Spacer()
                                                .frame(width: 7)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.bottom, 12)
                                        .offset(y: -4)
                                        VStack{
                                            Spacer()
                                                .frame(height: 34)
                                            ZStack{
                                                Rectangle()
                                                    .fill(.clear)
                                                    .frame(height: 24)
                                                    .compatGlassEffect(in: RoundedRectangle(cornerRadius: 12.0, style: .continuous))
                                                
                                                HStack{
                                                    Spacer()
                                                    Button {} label: {
                                                        Label("Mock send button", systemImage: "arrow.up")
                                                    }
                                                    .scaleEffect(0.5)
                                                    #if os(iOS)
                                                    .offset(x: 8)
                                                    #elseif os(macOS)
                                                    .offset(x: 2)
                                                    .scaleEffect(1.5)
                                                    #endif
                                                    .buttonBorderShape(.circle)
                                                    .buttonStyle(.borderedProminent)
                                                    .tint(preset.secondaryColor ?? Color.white)
                                                    .foregroundStyle(preset.secondaryHex != nil ? Color.white : Color.black)
                                                }
                                                .padding(4)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .background{
                                GeometryReader { proxy in
                                    Jellyfish(primaryColor: preset.primaryColor ?? Color.clear, secondaryColor: preset.secondaryColor ?? Color.clear, showJellyfish: isSelected)
                                        .frame(width: proxy.size.width * 5, height: proxy.size.height * 5)
                                        .scaleEffect(1/5, anchor: .center)
                                        .frame(width: proxy.size.width, height: proxy.size.height)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 16)
                                                .stroke(.gray.opacity(0.3), lineWidth: isSelected ? 2 : 0)
                                                .animation(.default, value: isSelected)
                                        }
                                }
                                .padding(.bottom, 8)
                            }
                            
                            Spacer()
                                .frame(height: 4)
                            Text(preset.name)
                                .font(.caption)
                                .lineLimit(2)
                                .opacity(isSelected ? 1 : 0.7)
                                .animation(.default, value: isSelected)
                        }
                    }
                    .frame(minHeight: 150)
                    .frame(maxWidth: 120)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(16)
        }
        .background{
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.platformSecondaryGroupedBackground)
        }
    }

    @ViewBuilder
    private func swatch(for preset: AgentColorPreset) -> some View {
        let isSelected = normalized(preset.primaryHex) == normalized(primaryHex)
                      && normalized(preset.secondaryHex) == normalized(secondaryHex)
        ZStack {
            if let primary = preset.primaryColor, let secondary = preset.secondaryColor {
                LinearGradient(
                    colors: [primary, secondary],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(Circle())
            } else {
                Circle()
                    .fill(Color.gray.opacity(0.15))
                    .overlay(
                        Image(systemName: "nosign")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    )
            }
            Circle()
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.5)
                .padding(-3)
        }
        .frame(width: 36, height: 36)
        .contentShape(Circle())
    }

    func normalized(_ hex: String?) -> String? {
        hex?.replacingOccurrences(of: "#", with: "").uppercased()
    }
}

extension Binding where Value == String {
    init(_ source: Binding<String?>, replacingNilWith defaultValue: String) {
        self.init(
            get: { source.wrappedValue ?? defaultValue },
            set: { source.wrappedValue = $0 }
        )
    }
}

#Preview {
    AgentSettings()
}
