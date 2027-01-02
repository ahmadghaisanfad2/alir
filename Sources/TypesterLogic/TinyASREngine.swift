import Foundation

/// Whether this build carries TinyASR (see `scripts/build-tinyasr.sh`).
public enum TinyASRRuntime {
    public static var isAvailable: Bool { engine != nil }

    public static let unavailableMessage = "This build of Alir was made without TinyASR, so its languages cannot be used."

    public static var engine: LocalTranscriptionEngine? {
        #if TYPESTER_TINYASR
        return TinyASREngine.shared
        #else
        return nil
        #endif
    }
}

/// Turns TinyASR's output into the text Alir types, and Alir's prompt into
/// TinyASR's context.
public enum TinyASRText {
    /// One recognized unit: a word, or a single character in Chinese.
    struct Word: Decodable, Equatable {
        let text: String
        /// Written without a space before it.
        let join: Bool?
    }

    static func words(fromJSON json: String) throws -> [Word] {
        try JSONDecoder().decode([Word].self, from: Data(json.utf8))
    }

    /// Joins words with spaces, except where TinyASR says there is none and
    /// between Chinese or Japanese characters. The second rule matters where
    /// two sentences meet: TinyASR never marks a sentence's first word.
    static func join(_ words: [Word]) -> String {
        var text = ""
        for word in words where !word.text.isEmpty {
            if let last = text.last, let first = word.text.first,
               word.join != true, !(isUnspaced(last) && isUnspaced(first)) {
                text.append(" ")
            }
            text += word.text
        }
        return text
    }

    /// Characters of scripts written without spaces: CJK punctuation, kana,
    /// Han and full-width forms. Not Hangul, which does use spaces.
    private static func isUnspaced(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        switch scalar {
        case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF:
            return true
        default:
            return false
        }
    }

    /// Dictionary terms as TinyASR context. It also learns pairs of
    /// neighbouring words, so terms need a separator it does not read across;
    /// a comma is not one, a lone bar is.
    static func context(fromPrompt prompt: String?) -> String? {
        guard let prompt, !prompt.isEmpty else { return nil }
        return prompt.replacingOccurrences(of: ", ", with: " | ")
    }

    /// Silence put before the recording. When speech starts on the very first
    /// sample (a push-to-talk key pressed mid-word), TinyASR's voice detector
    /// can miss the opening sentence; 0.1 s was too short to prevent it.
    static let leadingSilence = [Float](repeating: 0, count: 16_000 * 3 / 10)
}

/// Unpacks the gzip files the model packs are published as.
enum Gunzip {
    struct Failure: Error, LocalizedError {
        var errorDescription: String? { "The model file is damaged. Delete it and download it again." }
    }

    static func unpack(_ data: Data) throws -> Data {
        let data = data.startIndex == 0 ? data : Data(data)
        guard data.count > 18, data[0] == 0x1F, data[1] == 0x8B, data[2] == 8 else { throw Failure() }
        let flags = data[3]
        let end = data.count - 8
        var offset = 10
        if flags & 0x04 != 0 { // extra field
            offset += 2 + Int(data[offset]) + Int(data[offset + 1]) << 8
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 { // name, comment
            guard offset < end, let zero = data[offset..<end].firstIndex(of: 0) else { throw Failure() }
            offset = zero + 1
        }
        if flags & 0x02 != 0 { offset += 2 } // header checksum
        guard offset < end else { throw Failure() }

        guard let unpacked = try? (data.subdata(in: offset..<end) as NSData).decompressed(using: .zlib) as Data else {
            throw Failure()
        }
        // The trailer ends with the unpacked size.
        let size = data[(data.count - 4)...].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard UInt32(truncatingIfNeeded: unpacked.count) == size else { throw Failure() }
        return unpacked
    }
}

#if TYPESTER_TINYASR
import tinyasr

/// On-device transcription through TinyASR, for one or several languages.
///
/// `language` is one TinyASR code, or several joined with commas, the main one
/// first. With several, `TinyASRLanguageSwitching` decides which part of the
/// recording is in which language. `modelFolder` is the pack of any of them:
/// the packs of the others are its neighbours.
///
/// Everything the library touches lives on one serial queue, because its
/// objects are not thread-safe. Cancelling the awaiting task stops before the
/// next piece of speech (at most 20 s of audio, a fraction of a second of
/// work). Packs stay loaded between dictations and are unloaded after ten idle
/// minutes, when another engine takes over, or when they are no longer used.
public final class TinyASREngine: LocalTranscriptionEngine, @unchecked Sendable {
    public static let shared = TinyASREngine()

    /// Unload after this long without a transcription.
    public static let idleUnloadDelay: TimeInterval = 10 * 60

    private let queue = DispatchQueue(label: "app.alir.tinyasr", qos: .userInitiated)

    // Queue-confined.
    /// Loaded packs by folder.
    private var packs: [URL: OpaquePointer] = [:]
    private var detector: TinyASRLanguageDetector?
    /// Where the last dictation ended, so an unclear start continues in it.
    private var lastLanguage: String?
    private var idleUnload: DispatchWorkItem?

    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .localModelsChanged,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let removed = note.userInfo?["removedFolder"] as? URL else { return }
            self?.queue.async { self?.unload(removed.standardizedFileURL) }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        packs.values.forEach { tinyasr_free($0) }
    }

    // MARK: LocalTranscriptionEngine

    public func prepare(modelFolder: URL) async {
        await prepare(modelFolder: modelFolder, language: nil)
    }

    public func prepare(modelFolder: URL, language: String?) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                do {
                    try self.load(Self.choices(language, modelFolder: modelFolder))
                } catch {
                    Debug.log("Local: preparing \(modelFolder.lastPathComponent) failed: \(error.localizedDescription)")
                }
                self.scheduleIdleUnload()
                continuation.resume()
            }
        }
    }

    public func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        guard !samples.isEmpty else { throw LocalTranscriptionError.emptyAudio }
        let cancelled = CancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                queue.async {
                    defer { self.scheduleIdleUnload() }
                    continuation.resume(with: Result {
                        if cancelled.isSet { throw CancellationError() }
                        let choices = Self.choices(language, modelFolder: modelFolder)
                        try self.load(choices)
                        let started = Date()
                        var words: [TinyASRText.Word] = []
                        for (choice, range) in self.plan(samples, choices: choices) {
                            words += try self.run(samples: samples[range], choice: choice, prompt: prompt, cancelled: cancelled)
                            self.lastLanguage = choice.code
                        }
                        Debug.log("Local: TinyASR transcribed \(String(format: "%.1f", Double(samples.count) / 16_000)) s in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
                        return TinyASRText.join(words)
                    })
                }
            }
        } onCancel: {
            cancelled.set()
        }
    }

    public func releaseModel() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.unloadAll()
                continuation.resume()
            }
        }
    }

    // MARK: Languages (queue only)

    /// A language to recognize, and the pack that knows it.
    private struct Choice {
        let code: String
        let folder: URL
    }

    private static func choices(_ language: String?, modelFolder: URL) -> [Choice] {
        let codes = (language ?? "").split(separator: ",").map(String.init)
        // No language is an error in TinyASR, whose message then says so.
        guard codes.count > 1 else {
            return [Choice(code: codes.first ?? "", folder: modelFolder.standardizedFileURL)]
        }
        let parent = modelFolder.deletingLastPathComponent()
        return codes.map { code in
            let pack = TinyASRCatalog.language(code: code)?.packID ?? modelFolder.lastPathComponent
            return Choice(code: code, folder: parent.appendingPathComponent(pack, isDirectory: true).standardizedFileURL)
        }
    }

    /// Which part of the recording to recognize in which language.
    private func plan(_ samples: [Float], choices: [Choice]) -> [(Choice, Range<Int>)] {
        let previous = choices.firstIndex { $0.code == lastLanguage } ?? 0
        guard choices.count > 1, let detector else { return [(choices[previous], 0..<samples.count)] }
        let started = Date()
        let pieces = TinyASRLanguageSwitching.pieces(of: samples)
        let evidence = pieces.map { detector.evidence(in: samples[$0], languages: choices.map(\.code)) }
        let languages = TinyASRLanguageSwitching.languages(for: evidence, previous: previous)
        let runs = TinyASRLanguageSwitching.runs(pieces: pieces, languages: languages)
        Debug.log("Local: TinyASR heard \(runs.map { choices[$0.language].code }.joined(separator: ", ")) in \(pieces.count) pieces, \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        return runs.map { (choices[$0.language], $0.samples) }
    }

    // MARK: Model lifetime (queue only)

    /// Loads the packs of `choices` and lets go of every other one.
    private func load(_ choices: [Choice]) throws {
        let wanted = Set(choices.map(\.folder))
        for folder in packs.keys where !wanted.contains(folder) { unload(folder) }
        for folder in wanted where packs[folder] == nil { packs[folder] = try Self.loadPack(folder) }

        guard choices.count > 1 else {
            detector = nil
            return
        }
        guard detector == nil else { return }
        do {
            detector = try TinyASRLanguageDetector(
                file: TinyASRLanguageDetector.bundledFile,
                voiceDetector: Self.voiceDetector(in: choices[0].folder),
                threads: Self.performanceCores
            )
        } catch {
            // Dictation still works, in the language used last.
            Debug.log("Local: TinyASR cannot tell languages apart: \(error.localizedDescription)")
        }
    }

    private static func voiceDetector(in folder: URL) throws -> Data {
        try Gunzip.unpack(Data(contentsOf: folder.appendingPathComponent(TinyASRCatalog.voiceDetectorFileName), options: .mappedIfSafe))
    }

    private static func loadPack(_ folder: URL) throws -> OpaquePointer {
        let modelFile = folder.appendingPathComponent(TinyASRCatalog.modelFileName)
        let detectorFile = folder.appendingPathComponent(TinyASRCatalog.voiceDetectorFileName)
        guard FileManager.default.fileExists(atPath: modelFile.path),
              FileManager.default.fileExists(atPath: detectorFile.path) else {
            throw LocalTranscriptionError.noModelInstalled
        }

        let started = Date()
        var message = [CChar](repeating: 0, count: 512)
        let created: OpaquePointer?
        do {
            let model = try Gunzip.unpack(Data(contentsOf: modelFile, options: .mappedIfSafe))
            let detector = try voiceDetector(in: folder)
            created = model.withUnsafeBytes { model in
                detector.withUnsafeBytes { detector in
                    tinyasr_load(
                        model.bindMemory(to: UInt8.self).baseAddress, model.count,
                        detector.bindMemory(to: UInt8.self).baseAddress, detector.count,
                        &message, message.count
                    )
                }
            }
        } catch {
            throw LocalTranscriptionError.engine(error.localizedDescription)
        }
        guard let created else {
            throw LocalTranscriptionError.engine("TinyASR could not load \(folder.lastPathComponent): \(String(cString: message))")
        }
        tinyasr_set_threads(created, performanceCores)
        Debug.log("Local: TinyASR loaded \(folder.lastPathComponent) in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        return created
    }

    private func unload(_ folder: URL) {
        guard let pack = packs.removeValue(forKey: folder) else { return }
        tinyasr_free(pack)
        Debug.log("Local: TinyASR unloaded \(folder.lastPathComponent)")
    }

    private func unloadAll() {
        idleUnload?.cancel()
        idleUnload = nil
        packs.keys.forEach(unload)
        detector = nil
    }

    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        guard !packs.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in self?.unloadAll() }
        idleUnload = work
        queue.asyncAfter(deadline: .now() + Self.idleUnloadDelay, execute: work)
    }

    /// The library asks for performance cores only: work is split evenly, so
    /// one slow core would hold up the rest.
    private static let performanceCores: UInt32 = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return UInt32(count)
        }
        // Intel: no performance levels, so every physical core.
        if sysctlbyname("hw.physicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return UInt32(count)
        }
        return 2
    }()

    // MARK: Decoding (queue only)

    private func run(samples: ArraySlice<Float>, choice: Choice, prompt: String?, cancelled: CancelFlag) throws -> [TinyASRText.Word] {
        guard let pack = packs[choice.folder] else { throw LocalTranscriptionError.noModelInstalled }
        var message = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(pack, choice.code, 0, &message, message.count) else {
            throw LocalTranscriptionError.engine(String(cString: message))
        }
        defer { tinyasr_file_free(file) }
        if let context = TinyASRText.context(fromPrompt: prompt) {
            tinyasr_file_set_context(file, context, nil, nil, 0)
        }
        for chunk in [TinyASRText.leadingSilence[...], samples] {
            chunk.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
        }
        tinyasr_file_finish(file)

        var words: [TinyASRText.Word] = []
        while let json = tinyasr_file_next(file) {
            if cancelled.isSet { throw CancellationError() }
            do {
                words += try TinyASRText.words(fromJSON: String(cString: json))
            } catch {
                throw LocalTranscriptionError.engine("TinyASR returned an unreadable result.")
            }
        }
        if cancelled.isSet { throw CancellationError() }
        return words
    }
}

/// TinyASR's spoken-language detector (tinylid). Not thread-safe as used here:
/// it belongs to the engine's queue.
final class TinyASRLanguageDetector {
    private struct Failure: Error, LocalizedError {
        let errorDescription: String?
    }

    private let model: OpaquePointer
    /// The detector's own languages, in the order of its output.
    let classes: [String]

    /// In the app's Resources (see build-release.sh); for `swift run` and
    /// tests, where build-tinyasr.sh put it.
    static var bundledFile: URL? {
        let name = "tinylid.bin.gz"
        let development = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Vendor/tinyasr", isDirectory: true)
        return [Bundle.main.resourceURL, development]
            .compactMap { $0?.appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    init(file: URL?, voiceDetector: Data, threads: UInt32) throws {
        guard let file else { throw Failure(errorDescription: "its model is missing from the app") }
        let data = try Gunzip.unpack(Data(contentsOf: file, options: .mappedIfSafe))
        guard let model = data.withUnsafeBytes({ tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) else {
            throw Failure(errorDescription: "its model could not be read")
        }
        tinylid_set_threads(model, threads)
        _ = voiceDetector.withUnsafeBytes { tinylid_set_vad(model, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        self.model = model
        classes = (0..<tinylid_num_languages(model)).map { String(cString: tinylid_language(model, $0)) }
    }

    deinit { tinylid_free(model) }

    /// Compares `languages` (TinyASR codes) on the speech in `samples`.
    func evidence(in samples: ArraySlice<Float>, languages: [String]) -> TinyASRLanguageSwitching.Evidence {
        let nothing = TinyASRLanguageSwitching.Evidence.none(languages: languages.count)
        var speech = [Float](repeating: 0, count: samples.count)
        let length = samples.withUnsafeBufferPointer { tinylid_speech(model, $0.baseAddress, $0.count, &speech) }
        guard length > 0 else { return nothing }

        var chances = [Float](repeating: 0, count: classes.count)
        guard tinylid_predict_parallel(model, speech, Int(length), UInt32(TinyASRLanguageSwitching.sampleRate), 0, &chances) == 0 else {
            return nothing
        }
        // Also counts a close relative that was not picked (Malay) towards the
        // picked language it resembles most (Indonesian).
        var restricted = chances
        guard tinylid_restrict(model, chances, languages.joined(separator: ","), &restricted) == 0 else { return nothing }
        let shares = languages.map { code -> Double in
            let name = TinyASRCatalog.spokenLanguage(ofCode: code)
            return classes.firstIndex(of: name).map { Double(restricted[$0]) } ?? 0
        }
        let total = shares.reduce(0, +)
        guard total > 0 else { return nothing }
        return .init(
            shares: shares.map { $0 / total },
            speech: Double(length) / Double(TinyASRLanguageSwitching.sampleRate)
        )
    }
}

/// Set from the cancelling thread, read on the engine's queue.
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
}
#endif
