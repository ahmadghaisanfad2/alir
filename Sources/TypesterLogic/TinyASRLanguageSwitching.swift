import Foundation

/// Splits one dictation into stretches of a single language, for when the user
/// dictates with several TinyASR languages. TinyASR itself recognizes exactly
/// one language at a time and never guesses which.
///
/// The recording is cut at pauses, each piece is given to the language
/// detector, and neighbouring pieces in the same language are put back
/// together. A dictation in one language is therefore recognized in one go,
/// exactly as if only that language were picked.
enum TinyASRLanguageSwitching {
    static let sampleRate = 16_000

    /// What the detector heard in one piece.
    struct Evidence: Equatable {
        /// How likely each picked language is, compared with the other picked
        /// ones only. In the order of the languages, adding up to 1.
        let shares: [Double]
        /// Seconds of speech the shares are based on.
        let speech: Double

        /// Nothing to go by: silence, or a failed detection.
        static func none(languages: Int) -> Evidence {
            Evidence(shares: Array(repeating: 1 / Double(max(languages, 1)), count: languages), speech: 0)
        }
    }

    struct Run: Equatable {
        /// Index into the picked languages.
        let language: Int
        let samples: Range<Int>
    }

    // MARK: Cutting at pauses

    private static let frame = sampleRate / 50 // 20 ms
    /// Shorter gaps occur inside ordinary sentences.
    private static let shortestPause = 18 // frames, 0.36 s

    /// Cuts in the middle of every pause. The pieces cover the whole recording,
    /// so a pause that was not really one loses no sound.
    static func pieces(of samples: [Float]) -> [Range<Int>] {
        guard !samples.isEmpty else { return [] }
        let levels = stride(from: 0, to: samples.count, by: frame).map { start -> Float in
            let end = min(start + frame, samples.count)
            var sum: Float = 0
            for index in start..<end { sum += samples[index] * samples[index] }
            return (sum / Float(end - start)).squareRoot()
        }
        let threshold = silenceThreshold(levels)

        var cuts: [Int] = []
        var lastLoud: Int?
        for (index, level) in levels.enumerated() where level > threshold {
            if let last = lastLoud, index - last - 1 >= shortestPause {
                cuts.append((last + 1 + index) / 2 * frame)
            }
            lastLoud = index
        }
        let edges = [0] + cuts + [samples.count]
        return zip(edges, edges.dropFirst()).map { $0..<$1 }
    }

    /// Between the room and the voice, so that a noisy room still has pauses
    /// and a quiet voice is not taken for one.
    private static func silenceThreshold(_ levels: [Float]) -> Float {
        let sorted = levels.sorted()
        let room = sorted[sorted.count / 10]
        let voice = sorted[min(sorted.count * 9 / 10, sorted.count - 1)]
        return max(0.001, min(room * 3, (room + voice) / 2), voice * 0.05)
    }

    // MARK: Choosing languages

    /// How much likelier another language must be before the dictation is taken
    /// to have switched to it. A loanword or a mumbled word between two pieces
    /// has to beat this twice, there and back.
    private static let switchCost = log(4.0)
    /// The same for a dictation that starts in another language than the
    /// previous one ended in.
    private static let startCost = log(2.0)
    /// No single piece is ever certain.
    private static let smallestShare = 0.01
    /// A piece with less speech than this counts for proportionally less.
    private static let enoughSpeech = 1.0

    /// The likeliest language of each piece, given its neighbours (Viterbi).
    /// - Parameter previous: the language to lean towards at the start.
    static func languages(for evidence: [Evidence], previous: Int) -> [Int] {
        guard let count = evidence.first?.shares.count, count > 0 else { return [] }

        func score(_ piece: Evidence, _ language: Int) -> Double {
            log(max(piece.shares[language], smallestShare)) * min(1, piece.speech / enoughSpeech)
        }

        var best = (0..<count).map { score(evidence[0], $0) - ($0 == previous ? 0 : startCost) }
        var cameFrom: [[Int]] = []
        for piece in evidence.dropFirst() {
            var next = best
            var origins = Array(0..<count)
            for language in 0..<count {
                for origin in 0..<count where origin != language && best[origin] - switchCost > next[language] {
                    next[language] = best[origin] - switchCost
                    origins[language] = origin
                }
                next[language] += score(piece, language)
            }
            best = next
            cameFrom.append(origins)
        }

        // On a tie, the language that is already in use.
        var language = best.indices.max { (best[$0], $0 == previous ? 1 : 0) < (best[$1], $1 == previous ? 1 : 0) } ?? 0
        var path = [language]
        for origins in cameFrom.reversed() {
            language = origins[language]
            path.append(language)
        }
        return path.reversed()
    }

    /// Puts neighbouring pieces in the same language back together.
    static func runs(pieces: [Range<Int>], languages: [Int]) -> [Run] {
        var runs: [Run] = []
        for (piece, language) in zip(pieces, languages) {
            if let last = runs.last, last.language == language {
                runs[runs.count - 1] = Run(language: language, samples: last.samples.lowerBound..<piece.upperBound)
            } else {
                runs.append(Run(language: language, samples: piece))
            }
        }
        return runs
    }
}
