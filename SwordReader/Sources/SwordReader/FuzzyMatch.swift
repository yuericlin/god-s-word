// FuzzyMatch.swift
// Fuzzy matching over verse text (REQ-SE-3): the scoring
// core for search's fuzzy tier. A query breaks into
// elements — words in letter-built scripts, and runs of
// single characters in scripts without word units
// (Chinese, Japanese, Korean, Thai...). A run the caller
// could segment into words (the app's NLTokenizer) carries
// those words too. A fuzzy verse is one where every
// element matches somewhere in the verse: a word as a
// whole or partial (substring) word match, in any
// position, a character run by its Gestalt likeness to
// the verse's best-matching window, and a segmented run
// by whichever of its two likenesses — Gestalt, or its
// words' length-weighted likeness — is higher. The
// verse's
// likeness score is the average of the elements'
// likenesses. A query word the version does not contain
// at all is first corrected against the version's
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
    /// digits, lowercased. The tokenisation the verse
    /// scoring and the index's vocabulary share. Scripts
    /// without word boundaries yield whole runs between
    /// punctuation; `elements(in:)` is what breaks those
    /// runs down for fuzzy matching (REQ-SE-3).
    public static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// Whether a word can be spelling-corrected at all:
    /// built from letters of the Latin, Greek or
    /// Cyrillic scripts (digits allowed). Correction is
    /// spellfix's weighted edit distance, and those are
    /// the scripts its letter costs actually cover —
    /// measured: Latin folds accents (distance 0) and
    /// prices sound-alikes (40), Greek and Cyrillic
    /// price substitutions for real, and unrelated words
    /// in those scripts find nothing. For every other
    /// script measured — Chinese, Japanese, Korean,
    /// Hebrew, Arabic, Armenian, Georgian, Thai, Hindi,
    /// Ethiopic — spellfix reports unrelated words as
    /// nearly identical (distance 0), whatever the
    /// script's own spelling rules: its costs cannot
    /// judge them. Such words are never corrected, and
    /// never enter the vocabulary.
    public static func correctionEligible(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy { character in
            (character.isLetter || character.isNumber)
                && character.unicodeScalars.allSatisfy { scalar in
                    inCoveredScript(scalar)
                        || (0x0030...0x0039).contains(scalar.value)
                }
        }
    }

    /// Whether a scalar sits in the Latin, Greek or
    /// Cyrillic ranges — the letter-built scripts
    /// spellfix's costs cover, and the scripts whose
    /// characters group into word elements.
    private static func inCoveredScript(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (0x0041...0x005A).contains(value)
            || (0x0061...0x007A).contains(value)
            || (0x00C0...0x024F).contains(value)
            || (0x0370...0x03FF).contains(value)
            || (0x0400...0x052F).contains(value)
            || (0x1E00...0x1EFF).contains(value)
            || (0x1F00...0x1FFF).contains(value)
    }

    /// One unit of a fuzzy query: a word in a letter-built
    /// script, a run of characters in a script without
    /// word units matched character by character, or such
    /// a run together with the words the caller segmented
    /// it into (REQ-SE-3).
    public enum FuzzyElement: Equatable {
        case word(String)
        case charRun(String)
        case segmentedRun(run: String, words: [String])
    }

    /// A query broken into its fuzzy elements, in order:
    /// maximal runs of Latin, Greek or Cyrillic letters
    /// (and digits) become word elements; every other
    /// letter — a Chinese character, a Hangul syllable, a
    /// kana, a Thai character — joins a character run,
    /// broken at punctuation and at script changes. This
    /// is the naive segmentation for scripts whose words
    /// are not built from letters: single characters are
    /// the units, and adjacency is the scoring's business
    /// (see `charRunScore`).
    public static func elements(in query: String) -> [FuzzyElement] {
        var elements: [FuzzyElement] = []
        var word = ""
        var run = ""
        func flushWord() {
            if !word.isEmpty { elements.append(.word(word)); word = "" }
        }
        func flushRun() {
            if !run.isEmpty { elements.append(.charRun(run)); run = "" }
        }
        for character in query.lowercased() {
            guard character.isLetter || character.isNumber else {
                flushWord()
                flushRun()
                continue
            }
            if character.isNumber
                || character.unicodeScalars.allSatisfy({ inCoveredScript($0) }) {
                flushRun()
                word.append(character)
            } else {
                flushWord()
                run.append(character)
            }
        }
        flushWord()
        flushRun()
        return elements
    }

    /// The likeness (0...1) of `verseText` for a query
    /// given as elements, or nil when some element does
    /// not match the verse at all. `corrections` maps a
    /// query word to the vocabulary word that replaces it
    /// and that correction's likeness. Per word element,
    /// the best verse word decides: a whole-word match
    /// scores 1, a partial (substring) match — the query
    /// word inside a verse word, or a verse word inside
    /// the query word — scores 0.75 plus 0.25 of the
    /// matched fraction (the shorter over the longer
    /// length), so a genuine partial match always lands
    /// at or above 0.75 and a whole word at 1. A partial
    /// counts only when the shorter side has at least two
    /// characters, so a stray one-letter word cannot
    /// stand in for a longer one. A character-run element
    /// scores by Gestalt likeness (see `charRunScore`); a
    /// segmented run scores by the higher of that and its
    /// words' average likeness (see `segmentedRunScore`).
    /// The verse's score is the elements' average.
    public static func score(
        elements: [FuzzyElement], verseText: String,
        corrections: [String: (word: String, likeness: Double)] = [:]
    ) -> Double? {
        guard !elements.isEmpty else { return nil }
        let verseWords = words(in: verseText)
        guard !verseWords.isEmpty else { return nil }
        let lowered = verseText.lowercased()
        var total = 0.0
        for element in elements {
            let elementScore: Double?
            switch element {
            case .word(let query):
                elementScore = wordScore(
                    query, in: verseWords, correction: corrections[query])
            case .charRun(let run):
                elementScore = charRunScore(run, in: lowered)
            case .segmentedRun(let run, let words):
                elementScore = segmentedRunScore(
                    run, words: words, in: lowered)
            }
            guard let elementScore else { return nil }
            total += elementScore
        }
        return total / Double(elements.count)
    }

    /// One segmented run's likeness in a verse: the
    /// highest of the run's Gestalt likeness, its
    /// words' length-weighted likeness, and its
    /// longest-common-subsequence likeness — the share of
    /// the run's characters the verse accounts for. A
    /// word present anywhere in the verse accounts for
    /// all its characters, an absent word for its own
    /// Gestalt likeness times its length, and a word
    /// sharing no character with the verse for none of
    /// them: 律法下做律法 against 1 Cor 9:20 （作， not
    /// 做） accounts for five of its six characters.
    /// The subsequence likeness — how many of the
    /// run's characters appear in the verse in order,
    /// over the run's length — needs no segmentation
    /// at all, so a coarse cut cannot hide a match the
    /// characters themselves make; order still counts,
    /// so scattered characters in the wrong order do
    /// not score in full. Segmentation only ever
    /// adds: words matched out of order or across an
    /// inserted particle score where the run's
    /// contiguity-leaning Gestalt likeness cannot, and
    /// a substituted character poisoning its word
    /// cannot drag the element below the Gestalt
    /// score. Nil when no likeness matches at all.
    private static func segmentedRunScore(
        _ run: String, words: [String], in loweredVerse: String
    ) -> Double? {
        let gestalt = charRunScore(run, in: loweredVerse)
        guard !words.isEmpty else { return gestalt }
        var accounted = 0.0
        for word in words {
            if loweredVerse.contains(word) {
                accounted += Double(word.count)
            } else if let likeness = charRunScore(
                word, in: loweredVerse) {
                accounted += likeness * Double(word.count)
            }
        }
        let weighted = accounted / Double(run.count)
        let subsequence = Double(longestCommonSubsequence(
            Array(run), Array(loweredVerse)))
            / Double(run.count)
        let best = max(gestalt ?? 0, weighted, subsequence)
        return best > 0 ? best : nil
    }

    /// The longest common subsequence length of two
    /// character arrays — the most characters of `a`
    /// that appear in `b` in order, gaps allowed.
    /// Classic dynamic programming; runs are
    /// query-length, so this is cheap against a verse.
    private static func longestCommonSubsequence(
        _ a: [Character], _ b: [Character]
    ) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: b.count + 1)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            for j in 1 ... b.count {
                current[j] = a[i - 1] == b[j - 1]
                    ? previous[j - 1] + 1
                    : max(previous[j], current[j - 1])
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The second-order correction's bound (REQ-SE-3):
    /// BM25 may raise a fuzzy score by at most this
    /// share of the distance left to 1, and never
    /// lowers it.
    public static let bm25Alpha = 0.10

    /// A verse's normalized BM25 for the query's
    /// segmented words, in 0...1: the standard BM25
    /// sum (k1 1.2, b 0.75) over the words, divided by
    /// its theoretical maximum for the query — every
    /// word's idf times (k1 + 1) — so the value is
    /// comparable across queries. `terms` carries each
    /// distinct word's inverse document frequency in
    /// the version and its occurrence count in the
    /// verse; lengths are character counts. Rare words
    /// weigh more than common ones, and repeated
    /// matches in a short verse beat scattered matches
    /// in a long one.
    public static func normalizedBM25(
        terms: [(idf: Double, frequency: Int)],
        verseLength: Int, averageVerseLength: Double
    ) -> Double {
        let k1 = 1.2
        let b = 0.75
        guard averageVerseLength > 0 else { return 0 }
        var sum = 0.0
        var maximum = 0.0
        for term in terms {
            maximum += term.idf * (k1 + 1)
            guard term.frequency > 0 else { continue }
            let frequency = Double(term.frequency)
            let lengthNorm = 1 - b
                + b * Double(verseLength) / averageVerseLength
            sum += term.idf * frequency * (k1 + 1)
                / (frequency + k1 * lengthNorm)
        }
        guard maximum > 0 else { return 0 }
        return min(1, sum / maximum)
    }

    /// A fuzzy score corrected by normalized BM25
    /// (REQ-SE-3): the first-order likeness raised
    /// toward 1 by `bm25Alpha` of the remaining
    /// distance, scaled by the BM25 value — bounded,
    /// and never a demotion, so no verse the likeness
    /// showed is pushed under a display floor by the
    /// correction. It orders near-equals: verses tied
    /// on likeness separate by how rare and how
    /// concentrated their matched words are.
    public static func correctedScore(
        _ score: Double, normalizedBM25: Double
    ) -> Double {
        score + bm25Alpha * normalizedBM25 * (1 - score)
    }

    /// One character run's likeness in a verse: the
    /// Gestalt (Ratcliff-Obershelp) share of the run's
    /// best-matching window of the verse — slide a
    /// window the run's own length across the verse and
    /// take the window whose Gestalt matching count is
    /// highest, over the run's length. Gestalt matching
    /// counts the characters two strings share as
    /// matching blocks: the longest block they have in
    /// common, then the same again on the parts before
    /// and after it, recursively — so blocks are always
    /// in order and lean contiguous, scattered
    /// characters match only as isolated blocks, and
    /// reordered characters lose the blocks they break.
    /// It is the likeness of Python's difflib, applied
    /// to the best window because a verse is a text to
    /// search in, not a string to compare whole. A run
    /// sharing no character with the verse does not
    /// match; a one-character run is presence alone.
    private static func charRunScore(
        _ run: String, in loweredVerse: String
    ) -> Double? {
        let query = Array(run)
        let verse = Array(loweredVerse)
        guard !query.isEmpty, !verse.isEmpty else { return nil }
        var best = 0
        let width = min(query.count, verse.count)
        for start in 0 ... verse.count - width {
            let window = Array(verse[start ..< start + width])
            best = max(best, gestaltMatched(query, window))
            if best == query.count { break }
        }
        guard best > 0 else { return nil }
        return Double(best) / Double(query.count)
    }

    /// The Gestalt matching count between two character
    /// arrays: the length of their longest common
    /// contiguous block, plus the counts of the parts
    /// before and after that block, recursively.
    private static func gestaltMatched(
        _ a: [Character], _ b: [Character]
    ) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var bestLength = 0
        var bestA = 0
        var bestB = 0
        var previous = [Int](repeating: 0, count: b.count + 1)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            for j in 1 ... b.count {
                current[j] = a[i - 1] == b[j - 1]
                    ? previous[j - 1] + 1 : 0
                if current[j] > bestLength {
                    bestLength = current[j]
                    bestA = i - bestLength
                    bestB = j - bestLength
                }
            }
            swap(&previous, &current)
        }
        guard bestLength > 0 else { return 0 }
        let left = gestaltMatched(Array(a[..<bestA]),
                                   Array(b[..<bestB]))
        let right = gestaltMatched(
            Array(a[(bestA + bestLength)...]),
            Array(b[(bestB + bestLength)...]))
        return bestLength + left + right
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
