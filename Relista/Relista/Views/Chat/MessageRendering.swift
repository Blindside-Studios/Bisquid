//
//  MessageRendering.swift
//  Relista
//

import SwiftUI

/// How an assistant message's text is drawn. Formatted is a single SwiftUI `Text`, which is far
/// cheaper to keep on screen than Textual's view-per-block rendering; that cost is what made
/// scrolling long chats slow.
enum MessageRenderMode: String, CaseIterable, Identifiable {
    case unformatted
    case formatted
    case rich

    static let storageKey = "DefaultMessageRenderMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unformatted: "Unformatted"
        case .formatted: "Formatted"
        case .rich: "Rich Text"
        }
    }

    var symbol: String {
        switch self {
        case .unformatted: "text.justify"
        case .formatted: "text.redaction"
        case .rich: "character.text.justify"
        }
    }
}

/// Inline Markdown only (italics, bold, inline code, links), with line breaks and blank lines
/// kept exactly as written. Results are cached because bodies re-run far more often than text changes.
enum InlineMarkdown {
    private final class Box {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 500
        return cache
    }()

    private static let options = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace,
        failurePolicy: .returnPartiallyParsedIfPossible
    )

    static func attributed(_ text: String) -> AttributedString {
        let key = text as NSString
        if let cached = cache.object(forKey: key) { return cached.value }
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        cache.setObject(Box(parsed), forKey: key)
        return parsed
    }
}

#if os(iOS)
/// Read-only text view with precise range selection, which SwiftUI's `Text` doesn't offer on iOS.
struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

struct SelectTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
