// BibleSearch.swift
// Full-text search over a Bible version's verse text
// (REQ-SE-2/3). The corpus is the version's verses in Bible
// order; a search is a case-insensitive phrase containment
// check per verse, which also serves languages without word
// boundaries (Chinese text has no spaces to tokenise). The
// app builds and stores the corpus per version (the search
// index, REQ-SE-6); this enum is the pure matching core.

import Foundation

public enum BibleSearch {

    /// One verse of a version's searchable corpus.
    public struct Entry: Codable, Equatable, Sendable {
        /// 0-based book index across both testaments (0...65).
        public var overall: Int
        public var chapter: Int
        public var verse: Int
        public var text: String

        public init(overall: Int, chapter: Int, verse: Int, text: String) {
            self.overall = overall
            self.chapter = chapter
            self.verse = verse
            self.text = text
        }
    }

    /// One matching verse.
    public struct Hit: Codable, Equatable, Sendable {
        public var overall: Int
        public var chapter: Int
        public var verse: Int

        public init(overall: Int, chapter: Int, verse: Int) {
            self.overall = overall
            self.chapter = chapter
            self.verse = verse
        }

        /// The reference-chapter target a tap on this hit opens
        /// (REQ-SE-4).
        public var target: ScriptureReferenceTarget {
            ScriptureReferenceTarget(
                testament: overall < 39 ? 1 : 2,
                book: overall < 39 ? overall + 1 : overall - 39 + 1,
                chapter: chapter, verses: [verse])
        }
    }

    /// One fuzzy matching verse with its likeness score
    /// (0...1, `FuzzyMatch`), presented in the fuzzy
    /// section in score order (REQ-SE-3).
    public struct ScoredHit: Codable, Equatable, Sendable {
        public var hit: Hit
        public var score: Double

        public init(hit: Hit, score: Double) {
            self.hit = hit
            self.score = score
        }
    }

    /// The verses whose text contains `query` as a phrase
    /// (case-insensitive), in Bible order. `testament` (1 or 2)
    /// and `book` (0-based overall) restrict the scope when
    /// non-nil. An empty query matches nothing.
    public static func search(entries: [Entry], query: String,
                              testament: Int? = nil, book: Int? = nil)
        -> [Hit]
    {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return [] }
        return entries.compactMap { entry in
            if let testament, (entry.overall < 39 ? 1 : 2) != testament {
                return nil
            }
            if let book, entry.overall != book { return nil }
            return entry.text.range(of: phrase, options: .caseInsensitive) != nil
                ? Hit(overall: entry.overall, chapter: entry.chapter,
                      verse: entry.verse)
                : nil
        }
    }

    /// Group hits by book, preserving Bible order: each group
    /// is the book's overall index and its (chapter, verse)
    /// references in order (REQ-SE-3).
    public static func grouped(_ hits: [Hit])
        -> [(overall: Int, refs: [(chapter: Int, verse: Int)])]
    {
        var groups: [(overall: Int, refs: [(chapter: Int, verse: Int)])] = []
        for hit in hits {
            if groups.last?.overall == hit.overall {
                groups[groups.count - 1].refs.append((hit.chapter, hit.verse))
            } else {
                groups.append((hit.overall, [(hit.chapter, hit.verse)]))
            }
        }
        return groups
    }
}
