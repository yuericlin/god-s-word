// BibleSearchTests.swift
// Tests for the search matching core (REQ-SE-2/3): phrase
// containment, scope filters, grouping, and hit targets.

import XCTest
@testable import SwordReader

final class BibleSearchTests: XCTestCase {

    private func entry(_ overall: Int, _ chapter: Int, _ verse: Int,
                       _ text: String) -> BibleSearch.Entry
    {
        BibleSearch.Entry(overall: overall, chapter: chapter,
                          verse: verse, text: text)
    }

    // John is overall 42 (NT book 4); Genesis is 0; Romans 45.
    private var corpus: [BibleSearch.Entry] {
        [
            entry(0, 1, 1, "In the beginning God created the heaven and the earth."),
            entry(42, 3, 16, "For God so loved the world, that he gave his only begotten Son, that whosoever believeth in him should not perish, but have everlasting life."),
            entry(42, 3, 17, "For God sent not his Son into the world to condemn the world."),
            entry(42, 5, 24, "He that heareth my word, and believeth on him that sent me, hath everlasting life."),
            entry(45, 6, 23, "For the wages of sin is death; but the gift of God is eternal life."),
            entry(42, 3, 18, "神爱世人，甚至将他的独生子赐给他们，叫一切信他的，不至灭亡，反得永生。"),
        ]
    }

    func testPhraseMatchIsCaseInsensitive() {
        let hits = BibleSearch.search(entries: corpus, query: "EVERLASTING LIFE")
        XCTAssertEqual(hits.map { ($0.overall, $0.chapter, $0.verse) }
            .map { "\($0.0):\($0.1):\($0.2)" },
                       ["42:3:16", "42:5:24"])
    }

    func testPhraseMustMatchWhole() {
        // "eternal life" is a different phrase from
        // "everlasting life"; each finds only its own verse.
        let hits = BibleSearch.search(entries: corpus, query: "eternal life")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.overall, 45)
    }

    func testChineseSubstringMatch() {
        let hits = BibleSearch.search(entries: corpus, query: "独生子")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.verse, 18)
    }

    func testScopeFilters() {
        XCTAssertEqual(BibleSearch.search(entries: corpus, query: "God",
                                          testament: 1).count, 1)
        XCTAssertEqual(BibleSearch.search(entries: corpus, query: "God",
                                          testament: 2).count, 3)
        XCTAssertEqual(BibleSearch.search(entries: corpus, query: "God",
                                          book: 42).count, 2)
        XCTAssertEqual(BibleSearch.search(entries: corpus, query: "God").count, 4)
    }

    func testEmptyQueryMatchesNothing() {
        XCTAssertTrue(BibleSearch.search(entries: corpus, query: "").isEmpty)
        XCTAssertTrue(BibleSearch.search(entries: corpus, query: "  ").isEmpty)
    }

    func testGroupingPreservesBibleOrder() {
        let hits = BibleSearch.search(entries: corpus, query: "God")
        let groups = BibleSearch.grouped(hits)
        XCTAssertEqual(groups.map(\.overall), [0, 42, 45])
        XCTAssertEqual(groups[1].refs.map { "\($0.chapter):\($0.verse)" },
                       ["3:16", "3:17"])
    }

    func testHitTarget() {
        let hit = BibleSearch.Hit(overall: 42, chapter: 3, verse: 16)
        XCTAssertEqual(hit.target,
                       ScriptureReferenceTarget(testament: 2, book: 4,
                                                chapter: 3, verses: [16]))
        let ot = BibleSearch.Hit(overall: 0, chapter: 1, verse: 1)
        XCTAssertEqual(ot.target.testament, 1)
        XCTAssertEqual(ot.target.book, 1)
    }
}
