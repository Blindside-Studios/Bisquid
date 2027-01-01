//
//  MemoryChange.swift
//  Relista
//
//  Created by Nicolas Helbig on 01.01.27.
//

import Foundation

/// One edit to a memory list, described by the memory's text rather than its position.
///
/// The Squidlet can change the same list while an editor is open, so editors never write a
/// whole list back. They apply changes like these to whatever the list is at that moment.
enum MemoryChange: Codable, Equatable {
    case add(String)
    case replace(old: String, new: String)
    case delete(String)

    func apply(to memories: inout [String]) {
        switch self {
        case .add(let text):
            memories.append(text)
        case .replace(let old, let new):
            if let index = memories.firstIndex(of: old) {
                memories[index] = new
            } else {
                // Changed or removed in the meantime. Keep what was typed as a new memory
                // rather than overwrite another one.
                memories.append(new)
            }
        case .delete(let text):
            if let index = memories.firstIndex(of: text) {
                memories.remove(at: index)
            }
        }
    }
}

extension Array where Element == String {
    func applying(_ changes: [MemoryChange]) -> [String] {
        var result = self
        for change in changes { change.apply(to: &result) }
        return result
    }
}

/// A memory with a row ID unique within its list. The ID is the memory's content hash (the
/// same one the memory tool uses), with a counter for exact duplicates, which would
/// otherwise share one.
struct MemoryRow: Identifiable {
    let id: String
    let index: Int
    let text: String

    static func rows(for memories: [String]) -> [MemoryRow] {
        var seen: [String: Int] = [:]
        return memories.enumerated().map { index, text in
            let hash = SyncedSettings.memoryID(for: text)
            let n = seen[hash, default: 0]
            seen[hash] = n + 1
            return MemoryRow(id: n == 0 ? hash : "\(hash)-\(n)", index: index, text: text)
        }
    }
}
