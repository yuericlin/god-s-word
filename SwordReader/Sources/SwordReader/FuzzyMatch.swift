// FuzzyMatch.swift
// Word-level fuzzy matching over verse text (REQ-SE-3):
// the scoring core for search's fuzzy tier. A fuzzy verse
// is one where every query word appears somewhere in the
// verse as a whole or partial (substring) word match, in
// any position; its likeness score is the average of the
// per-word likenesses. A query word the version does not
// contain at all is first corrected against the version's
// vocabulary (spellfix1, in the app's search index); the
// correction's own likeness — supplied by the caller,
// which owns the vocabulary — multiplies that word's
// score here. Pure and unit-tested; the app supplies the
// candidate verses from the FTS index, so nothing here
// ever scans a corpus.

import Foundation

public enum FuzzyMatch {

    /// The weakest likeness a fuzzy verse may carry and
    /// still be kept at all; the search sheet's display
    /// floor starts higher and steps down to this.
    public static let floor = 0.5

    /// The words of a text: maximal runs of letters and
    /// digits, lowercased. The one tokenisation the query,
    /// the verse scoring and the index's vocabulary all
    /// share. Scripts without word boundaries yield whole
    /// runs between punctuation, which is why fuzzy
    /// matching is word-based in practice (REQ-SE-3).
    public static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// The likeness (0...1) of `verseText` for a query
    /// given as words, or nil when some query word does
    /// not match the verse at all. `corrections` maps a
    /// query word to the vocabulary word that replaces it
    /// and that correction's likeness. Per word, the best
    /// verse word decides: a whole-word match scores 1, a
    /// partial (substring) match — the query word inside
    /// a verse word, or a verse word inside the query
    /// word — scores 0.75 plus 0.25 of the matched
    /// fraction (the shorter over the longer length), so
    /// a genuine partial match always lands at or above
    /// 0.75 and a whole word at 1. A partial counts only
    /// when the shorter side has at least two characters,
    /// so a stray one-letter word cannot stand in for a
    /// longer one. The verse's score is the words'
    /// average.
    public static func score(
        queryWords: [String], verseText: String,
        corrections: [String: (word: String, likeness: Double)] = [:]
    ) -> Double? {
        guard !queryWords.isEmpty else { return nil }
        let verseWords = words(in: verseText)
        guard !verseWords.isEmpty else { return nil }
        var total = 0.0
        for query in queryWords {
            guard let wordScore = wordScore(
                query, in: verseWords, correction: corrections[query])
            else { return nil }
            total += wordScore
        }
        return total / Double(queryWords.count)
    }

    /// One query word's likeness in a verse's words: the
    /// correction's likeness (1 when uncorrected) times
    /// the best match factor for the (possibly corrected)
    /// word — 1 for a whole-word match, the partial
    /// formula for a substring match, nil when the word
    /// appears in neither form.
    private static func wordScore(
        _ query: String, in verseWords: [String],
        correction: (word: String, likeness: Double)?
    ) -> Double? {
        let target = correction?.word ?? query
        let factor = correction?.likeness ?? 1.0
        var best: Double?
        for word in verseWords {
            if word == target {
                best = 1.0
                break
            }
            if min(word.count, target.count) >= 2,
               word.contains(target) || target.contains(word) {
                let fraction = Double(min(word.count, target.count))
                    / Double(max(word.count, target.count))
                let partial = 0.75 + 0.25 * fraction
                if partial > (best ?? 0) { best = partial }
            }
        }
        guard let best else { return nil }
        return factor * best
    }
}
