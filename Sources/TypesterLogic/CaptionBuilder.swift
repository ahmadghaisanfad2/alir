import CoreGraphics
import Foundation

/// One word of the live caption with its leading whitespace. Identity is the
/// word's position in the session, so a word keeps its view as it is revised
/// and as it turns from interim to final — only new words animate in.
public struct CaptionChunk: Identifiable, Equatable {
    public let id: Int
    public let text: String
    public let isFinal: Bool

    public init(id: Int, text: String, isFinal: Bool) {
        self.id = id
        self.text = text
        self.isFinal = isFinal
    }
}

public struct CaptionState: Equatable {
    /// The tail of the transcript that can be seen (plus a little slack).
    public var chunks: [CaptionChunk]
    /// Single-line width of `chunks`.
    public var naturalWidth: CGFloat

    public init(chunks: [CaptionChunk] = [], naturalWidth: CGFloat = 0) {
        self.chunks = chunks
        self.naturalWidth = naturalWidth
    }

    public static let empty = CaptionState()

    public var text: String { chunks.map(\.text).joined() }

    /// Whether going from `old` to this caption rewrites words already on
    /// screen: a word that becomes a different word, or words dropped from the
    /// end (a revised interim). Adding words, growing a word (sub-word tokens
    /// arriving) and old words scrolling off the front are not rewrites.
    ///
    /// A rewrite should be shown at once: animated, the old and the new words
    /// are drawn over each other while they cross-fade and slide.
    public func rewrites(_ old: CaptionState) -> Bool {
        guard let oldLast = old.chunks.last else { return false }
        guard let newLast = chunks.last, newLast.id >= oldLast.id else { return true }
        let newText = Dictionary(chunks.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        return old.chunks.contains { chunk in
            guard let text = newText[chunk.id] else { return false }
            return !text.hasPrefix(chunk.text)
        }
    }
}

/// Turns the streaming transcript into the HUD's one-line caption.
///
/// Pure logic: text measurement is injected, so the HUD passes its real font
/// and tests pass a fixed advance.
public enum CaptionBuilder {
    /// Splits `final + joiner + interim` into words that keep their leading
    /// whitespace, and keeps only as many trailing words as fit in
    /// `viewportWidth` plus `slack`. Older words are clipped off-screen anyway,
    /// and dropping them keeps layout cost flat on long dictations.
    public static func build(
        final: String,
        joiner: String?,
        interim: String,
        viewportWidth: CGFloat,
        slack: CGFloat = 120,
        measure: (String) -> CGFloat
    ) -> CaptionState {
        let finalPart = final + (joiner ?? "")
        let combined = finalPart + interim
        guard combined.contains(where: { !$0.isWhitespace }) else { return .empty }
        let finalLength = finalPart.count

        // Word runs, each carrying the whitespace in front of it. `end` is the
        // character offset just past the run, to tell final from interim.
        var runs: [(text: String, end: Int)] = []
        var current = ""
        var sawWord = false
        var offset = 0
        for character in combined {
            if character.isWhitespace, sawWord {
                runs.append((current, offset))
                current = ""
                sawWord = false
            }
            current.append(character)
            if !character.isWhitespace { sawWord = true }
            offset += 1
        }
        if sawWord {
            runs.append((current, offset))
        }

        // Walk back from the newest word until the viewport (and slack) is full.
        let budget = max(0, viewportWidth) + max(0, slack)
        var used: CGFloat = 0
        var firstVisible = runs.count
        while firstVisible > 0, used <= budget {
            firstVisible -= 1
            used += measure(runs[firstVisible].text)
        }

        var chunks: [CaptionChunk] = []
        chunks.reserveCapacity(runs.count - firstVisible)
        for index in firstVisible..<runs.count {
            var text = runs[index].text
            // The transcript's very first word must not start with a gap.
            if index == 0 {
                text = String(text.drop(while: \.isWhitespace))
            }
            chunks.append(CaptionChunk(
                id: index,
                text: text,
                // A word straddling the boundary is still being revised.
                isFinal: runs[index].end <= finalLength
            ))
        }

        let state = CaptionState(chunks: chunks, naturalWidth: 0)
        return CaptionState(chunks: chunks, naturalWidth: measure(state.text))
    }

    /// Width the HUD gives the caption: the widest it has been since it last
    /// appeared, so it only ever grows while words are on screen.
    ///
    /// Streaming providers revise their interim text all the time — a word
    /// re-spelled shorter, a trailing word dropped, the interim cleared when a
    /// final lands or on stop. Sized to the text itself, the capsule shrank
    /// and grew back on each of those, a few times a second.
    public static func heldWidth(_ caption: CaptionState, previous: CGFloat) -> CGFloat {
        caption.chunks.isEmpty ? 0 : max(previous, caption.naturalWidth)
    }
}
