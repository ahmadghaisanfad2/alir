import XCTest
@testable import TypesterCore

final class TinyASRCatalogTests: XCTestCase {
    func testEveryLanguageBelongsToExactlyOnePack() {
        let codes = TinyASRCatalog.languages.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count)
        XCTAssertEqual(codes.count, TinyASRCatalog.packs.reduce(0) { $0 + TinyASRCatalog.languages(inPack: $1.id).count })
        for language in TinyASRCatalog.languages {
            XCTAssertTrue(TinyASRCatalog.isPack(language.packID), language.code)
        }
        let names = TinyASRCatalog.languages.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "two languages would look the same in the picker")
    }

    func testPacksArePinnedChecksummedAndSelfContained() {
        XCTAssertEqual(Set(TinyASRCatalog.packs.map(\.id)).count, TinyASRCatalog.packs.count)
        for pack in TinyASRCatalog.packs {
            XCTAssertEqual(pack.family, .tinyASR)
            XCTAssertEqual(Set(pack.manifest.files.map(\.localPath)), [TinyASRCatalog.modelFileName, TinyASRCatalog.voiceDetectorFileName], pack.id)
            XCTAssertFalse(LocalModelCatalog.all.contains { $0.id == pack.id })
            for file in pack.manifest.files {
                XCTAssertEqual(file.revision.count, 40)
                guard case .sha256(let hex) = file.checksum else { return XCTFail("\(pack.id) is not SHA-256 checked") }
                XCTAssertEqual(hex.count, 64)
            }
        }
    }

    func testLanguagesLeadToTheRightPack() {
        XCTAssertEqual(TinyASRCatalog.language(code: "id")?.packID, "tinyasr-id-ms")
        XCTAssertEqual(TinyASRCatalog.language(code: "ms")?.packID, "tinyasr-id-ms")
        XCTAssertEqual(TinyASRCatalog.language(code: "en")?.packID, "tinyasr-en-ru-uk")
        XCTAssertEqual(TinyASRCatalog.language(code: "ar")?.packID, "tinyasr-ar")
        XCTAssertEqual(TinyASRCatalog.languages(inPack: "tinyasr-id-ms").first?.code, "id")
        XCTAssertEqual(TinyASRCatalog.packs.first?.name, "TinyASR Indonesian and Malay")
        XCTAssertFalse(TinyASRCatalog.isPack("whisper-tiny"))
    }

    func testMatchesSystemLanguages() {
        XCTAssertEqual(TinyASRCatalog.language(matching: ["id-ID", "en-US"])?.code, "id")
        XCTAssertEqual(TinyASRCatalog.language(matching: ["pt-BR"])?.code, "pt")
        XCTAssertEqual(TinyASRCatalog.language(matching: ["zh-Hant-TW"])?.code, "zh-Hant")
        XCTAssertEqual(TinyASRCatalog.language(matching: ["ar-EG"])?.code, "ar-EG")
        XCTAssertEqual(TinyASRCatalog.language(matching: ["zh"])?.code, "zh-Hans")
        XCTAssertEqual(TinyASRCatalog.language(matching: ["xx", "en-GB"])?.code, "en")
        XCTAssertNil(TinyASRCatalog.language(matching: ["xx"]))
        XCTAssertNil(TinyASRCatalog.language(matching: []))
    }
}

final class TinyASRLanguageSwitchingTests: XCTestCase {
    private typealias Switching = TinyASRLanguageSwitching

    private func tone(_ seconds: Double, level: Float = 0.2) -> [Float] {
        (0..<Int(seconds * 16_000)).map { level * sin(Float($0) * 0.2) }
    }

    /// A steady room sound, the same on every run.
    private func room(_ seconds: Double, level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { level * Float(($0 * 7919) % 200 - 100) / 100 }
    }

    private func said(_ shares: [Double], for speech: Double = 2) -> Switching.Evidence {
        .init(shares: shares, speech: speech)
    }

    func testCutsAtPausesWithoutLosingSound() {
        for level: Float in [0, 0.02] {
            let samples = tone(1) + room(0.6, level: level) + tone(1) + room(0.2, level: level) + tone(1)
            let pieces = Switching.pieces(of: samples)
            XCTAssertEqual(pieces.count, 2, "room \(level): only the long pause counts")
            XCTAssertEqual(pieces.first?.lowerBound, 0)
            XCTAssertEqual(pieces.last?.upperBound, samples.count)
            XCTAssertEqual(pieces.first?.upperBound, pieces.last?.lowerBound)
            XCTAssertEqual(Double(pieces[0].upperBound) / 16_000, 1.3, accuracy: 0.05)
        }
    }

    func testSilenceAndShortRecordingsAreOnePiece() {
        XCTAssertEqual(Switching.pieces(of: []), [])
        XCTAssertEqual(Switching.pieces(of: [0.1]), [0..<1])
        XCTAssertEqual(Switching.pieces(of: [Float](repeating: 0, count: 50_000)), [0..<50_000])
    }

    func testClearEvidenceSwitchesLanguage() {
        XCTAssertEqual(Switching.languages(for: [said([0.98, 0.01, 0.01]), said([0.01, 0.98, 0.01]), said([0.01, 0.01, 0.98])], previous: 0), [0, 1, 2])
        // "Okay, sounds good" between two Indonesian sentences.
        XCTAssertEqual(Switching.languages(for: [said([0.99, 0.01]), said([0.01, 0.99], for: 1.7), said([0.99, 0.01])], previous: 0), [0, 1, 0])
    }

    func testUnclearPiecesFollowTheirNeighbours() {
        XCTAssertEqual(Switching.languages(for: [said([0.99, 0.01]), said([0.3, 0.7]), said([0.99, 0.01])], previous: 1), [0, 0, 0])
        XCTAssertEqual(Switching.languages(for: [said([0.01, 0.99]), .none(languages: 2)], previous: 0), [1, 1])
        // A fraction of a second proves little, however sure the detector is.
        XCTAssertEqual(Switching.languages(for: [said([0.99, 0.01]), said([0.01, 0.99], for: 0.3), said([0.99, 0.01])], previous: 0), [0, 0, 0])
    }

    func testAnUnclearStartContinuesInThePreviousLanguage() {
        // "Halo", measured.
        XCTAssertEqual(Switching.languages(for: [said([0.43, 0.57], for: 0.7)], previous: 0), [0])
        XCTAssertEqual(Switching.languages(for: [said([0.43, 0.57], for: 0.7)], previous: 1), [1])
        XCTAssertEqual(Switching.languages(for: [.none(languages: 3)], previous: 2), [2])
        XCTAssertEqual(Switching.languages(for: [said([0.01, 0.99], for: 0.8)], previous: 0), [1])
        XCTAssertEqual(Switching.languages(for: [], previous: 0), [])
    }

    func testNeighboursInOneLanguageAreRecognizedTogether() {
        XCTAssertEqual(
            Switching.runs(pieces: [0..<5, 5..<9, 9..<12], languages: [0, 0, 1]),
            [.init(language: 0, samples: 0..<9), .init(language: 1, samples: 9..<12)]
        )
    }

    func testSpokenLanguageOfACode() {
        XCTAssertEqual(["ar-EG", "ar", "sr_latn", "ku-Sorani", "zh-Hant"].map(TinyASRCatalog.spokenLanguage(ofCode:)), ["ar", "ar", "sr", "ku-Sorani", "zh"])
    }
}

final class TinyASRTextTests: XCTestCase {
    private func join(_ json: String) throws -> String {
        TinyASRText.join(try TinyASRText.words(fromJSON: json))
    }

    func testJoinsWordsWithSpaces() throws {
        XCTAssertEqual(try join(#"[{"text":"Selamat","start":0.00,"end":0.40},{"text":"pagi.","start":0.40,"end":0.80}]"#), "Selamat pagi.")
        XCTAssertEqual(try join("[]"), "")
    }

    func testHonoursJoinAndKeepsChineseSentencesTogether() throws {
        XCTAssertEqual(
            try join(#"[{"text":"你","start":0,"end":1},{"text":"好。","start":1,"end":2,"join":true},{"text":"今","start":3,"end":4},{"text":"天","start":4,"end":5,"join":true}]"#),
            "你好。今天"
        )
        XCTAssertEqual(try join(#"[{"text":"ます。","start":0,"end":1},{"text":"今日は","start":1,"end":2}]"#), "ます。今日は")
        XCTAssertEqual(try join(#"[{"text":"用","start":0,"end":1},{"text":"iPhone","start":1,"end":2}]"#), "用 iPhone")
        XCTAssertEqual(try join(#"[{"text":"안녕하세요.","start":0,"end":1},{"text":"오늘","start":1,"end":2}]"#), "안녕하세요. 오늘")
    }

    func testUnreadableOutputThrows() {
        XCTAssertThrowsError(try TinyASRText.words(fromJSON: "nope"))
    }

    func testContextSeparatesTerms() {
        XCTAssertNil(TinyASRText.context(fromPrompt: nil))
        XCTAssertNil(TinyASRText.context(fromPrompt: ""))
        XCTAssertEqual(TinyASRText.context(fromPrompt: "Alir, Nuha Edu"), "Alir | Nuha Edu")
    }
}

final class GunzipTests: XCTestCase {
    // `printf 'hello alir\n' | gzip -n`, and the same with the file name kept.
    private let plain = Data(base64Encoded: "H4sIAAAAAAAAA8tIzcnJV0jMySziAgBY42eeCwAAAA==")!
    private let named = Data(base64Encoded: "H4sICMKuNWsAA2hlbGxvLnR4dADLSM3JyVdIzMks4gIAWONnngsAAAA=")!

    func testUnpacks() throws {
        XCTAssertEqual(try Gunzip.unpack(plain), Data("hello alir\n".utf8))
        XCTAssertEqual(try Gunzip.unpack(named), Data("hello alir\n".utf8), "header with a file name")
        XCTAssertEqual(try Gunzip.unpack((Data([0, 0]) + plain).dropFirst(2)), Data("hello alir\n".utf8), "a slice")
    }

    func testDamagedDataThrowsInsteadOfCrashing() {
        XCTAssertThrowsError(try Gunzip.unpack(Data()))
        XCTAssertThrowsError(try Gunzip.unpack(Data("not a gzip file at all".utf8)))
        XCTAssertThrowsError(try Gunzip.unpack(plain.dropLast(6)))
        for flag in [0x02, 0x04, 0x08, 0x10] as [UInt8] {
            var broken = Data([0x1F, 0x8B, 8, flag]) + Data(repeating: 0xFF, count: 20)
            XCTAssertThrowsError(try Gunzip.unpack(broken), "flag \(flag)")
            broken[2] = 0
            XCTAssertThrowsError(try Gunzip.unpack(broken))
        }
    }
}

@MainActor
final class TinyASRStoreTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private let suiteName = "alir-tinyasr-tests"
    private let whisper = FakeModelFixture.make(id: "fake-whisper", accuracy: 1)
    // Real pack ids over fake files, so languages resolve as in the app.
    private let indonesian = FakeModelFixture.make(id: "tinyasr-id-ms", accuracy: 3, family: .tinyASR)
    private let arabic = FakeModelFixture.make(id: "tinyasr-ar", accuracy: 3, family: .tinyASR)

    override func setUp() async throws {
        root = makeTemporaryDirectory("alir-tinyasr")
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeStore() -> LocalModelStore {
        LocalModelStore(
            modelsDirectory: root,
            transport: MockModelTransport(fixtures: [whisper, indonesian, arabic]),
            defaults: defaults,
            catalog: [whisper.model, indonesian.model, arabic.model],
            retryDelay: { _ in },
            hardware: HardwareProfile(chip: .appleSilicon, memoryBytes: 16 << 30, freeDiskBytes: 100 << 30)
        )
    }

    private func install(_ store: LocalModelStore, _ fixture: FakeModelFixture) async {
        guard let task = store.install(fixture.model.id) else { return XCTFail("install did not start") }
        await task.value
    }

    private func language(_ code: String) throws -> TinyASRLanguage {
        try XCTUnwrap(TinyASRCatalog.language(code: code))
    }

    private func codes(_ store: LocalModelStore) -> [String] { store.tinyASRLanguages.map(\.code) }

    private func get(_ store: LocalModelStore, _ code: String, _ fixture: FakeModelFixture) async throws {
        store.setTinyASRLanguage(try language(code), picked: true)
        await install(store, fixture)
    }

    func testPickedLanguagesAreUsedTogetherAndRemembered() async throws {
        let store = makeStore()
        try await get(store, "ms", indonesian)
        XCTAssertEqual(codes(store), ["ms"])
        store.setTinyASRLanguage(try language("ar-EG"), picked: true)
        XCTAssertEqual(codes(store), ["ms"], "not downloaded yet")
        await install(store, arabic)
        XCTAssertEqual(codes(store), ["ms", "ar-EG"])
        XCTAssertEqual(store.activeModelName, "TinyASR (Malay and Arabic (Egypt))")

        let folder = try XCTUnwrap(store.activeModelFolder)
        XCTAssertEqual(folder.lastPathComponent, indonesian.model.id)
        XCTAssertEqual(store.tinyASRLanguageCodes(forModelAt: folder), "ms,ar-EG")
        XCTAssertNil(store.tinyASRLanguageCodes(forModelAt: URL(fileURLWithPath: "/nope/whisper-tiny")))

        let relaunched = makeStore()
        XCTAssertEqual(codes(relaunched), ["ms", "ar-EG"])
        XCTAssertEqual(relaunched.tinyASRLanguageCodes(forModelAt: folder), "ms,ar-EG")
    }

    func testAPackStartsWithItsMainLanguage() async {
        let store = makeStore()
        await install(store, indonesian)
        XCTAssertEqual(codes(store), ["id"])
        XCTAssertEqual(store.installedTinyASRLanguages.map(\.code), ["id", "ms"])
    }

    func testVariantsThatSoundTheSameReplaceEachOther() async throws {
        let store = makeStore()
        try await get(store, "ar", arabic)
        try await get(store, "id", indonesian)
        store.setTinyASRLanguage(try language("ar-EG"), picked: true)
        XCTAssertEqual(codes(store), ["ar-EG", "id"])
        store.setTinyASRLanguage(try language("ms"), picked: true)
        XCTAssertEqual(codes(store), ["ar-EG", "id", "ms"])
    }

    func testUncheckingMovesOnAndKeepsTheLastLanguage() async throws {
        let store = makeStore()
        try await get(store, "id", indonesian)
        try await get(store, "ar", arabic)
        store.setTinyASRLanguage(try language("id"), picked: false)
        XCTAssertEqual(codes(store), ["ar"])
        XCTAssertEqual(store.activeModelID, arabic.model.id)
        XCTAssertEqual(store.activeModelFolder?.lastPathComponent, arabic.model.id)
        store.setTinyASRLanguage(try language("ar"), picked: false)
        XCTAssertEqual(codes(store), ["ar"])
    }

    func testALanguageUncheckedWhileDownloadingStaysUnchecked() async throws {
        let store = makeStore()
        try await get(store, "id", indonesian)
        store.setTinyASRLanguage(try language("ar"), picked: true)
        let task = store.install(arabic.model.id)
        store.setTinyASRLanguage(try language("ar"), picked: false)
        await task?.value
        XCTAssertTrue(store.state(for: arabic.model.id).isInstalled)
        XCTAssertEqual(codes(store), ["id"])
    }

    func testCheckingALanguageDoesNotReplaceWhisper() async throws {
        let store = makeStore()
        await install(store, whisper)
        try await get(store, "ms", indonesian)
        XCTAssertEqual(store.activeModelID, whisper.model.id)
        XCTAssertFalse(store.isTinyASRActive)
        XCTAssertNil(store.tinyASRLanguageCodes(forModelAt: try XCTUnwrap(store.activeModelFolder)))
        store.setActive(indonesian.model.id)
        XCTAssertTrue(store.isTinyASRActive)
        XCTAssertEqual(codes(store), ["ms"])
    }

    func testDeletingAPackKeepsTheOtherLanguagesThenFallsBack() async throws {
        let store = makeStore()
        try await get(store, "id", indonesian)
        try await get(store, "ar", arabic)
        await install(store, whisper)
        store.delete(indonesian.model.id)
        XCTAssertEqual(store.activeModelID, arabic.model.id)
        XCTAssertEqual(store.pickedTinyASRCodes, ["ar"])
        store.delete(arabic.model.id)
        XCTAssertEqual(store.activeModelID, whisper.model.id)
        XCTAssertEqual(store.pickedTinyASRCodes, [])
    }

    func testAdoptsTheLanguagesOfAlir129() async throws {
        let old = makeStore()
        await install(old, whisper)
        await install(old, indonesian)
        await install(old, arabic)
        for active in [whisper, arabic] {
            defaults.removeObject(forKey: "tinyASRLanguages")
            defaults.set(["tinyasr-id-ms": "ms", "tinyasr-ja": "ja"], forKey: "tinyASRPackLanguages")
            defaults.set(active.model.id, forKey: "localActiveModelID")
            let store = makeStore()
            XCTAssertEqual(codes(store), active.model.id == arabic.model.id ? ["ar", "ms"] : ["ms", "ar"])
            XCTAssertEqual(store.activeModelID, active.model.id)
            XCTAssertEqual(codes(makeStore()), codes(store))
        }
    }

    func testPacksAreNotRankedAgainstWhisper() {
        XCTAssertEqual(makeStore().assessments.map(\.model.id), [whisper.model.id])
    }
}

final class TinyASRRoutingTests: XCTestCase {
    func testPackFoldersGoToTinyASR() async throws {
        let folder = URL(fileURLWithPath: "/nope/tinyasr-id-ms", isDirectory: true)
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: folder), .tinyASR)
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: URL(fileURLWithPath: "/nope/whisper-tiny", isDirectory: true)), .whisperKit)

        let without = LocalTranscriptionRouter(whisperKit: StubEngine("kit"), whisperCpp: nil)
        do {
            _ = try await without.transcribe(samples: [0.1], language: "id", prompt: nil, modelFolder: folder)
            XCTFail("expected an error")
        } catch let error as LocalTranscriptionError {
            XCTAssertEqual(error, .engine(TinyASRRuntime.unavailableMessage))
        }
    }

    func testSwitchingEnginesReleasesThePreviousOne() async throws {
        let kit = StubEngine("kit"), tiny = StubEngine("tiny")
        let router = LocalTranscriptionRouter(whisperKit: kit, whisperCpp: nil, tinyASR: tiny)
        let pack = URL(fileURLWithPath: "/nope/tinyasr-ar", isDirectory: true)
        let whisper = URL(fileURLWithPath: "/nope/whisper-tiny", isDirectory: true)
        let first = try await router.transcribe(samples: [0.1], language: "ar", prompt: nil, modelFolder: pack)
        XCTAssertEqual(first, "tiny")
        _ = try await router.transcribe(samples: [0.1], language: nil, prompt: nil, modelFolder: whisper)
        XCTAssertEqual(tiny.releases, 1)
        XCTAssertEqual(kit.releases, 0)
    }

    func testClientSendsTheTinyASRLanguagesNotTheHints() {
        let engine = StubEngine("halo")
        let client = LocalWhisperClient(
            engine: engine,
            modelFolder: { URL(fileURLWithPath: "/nope/tinyasr-id-ms", isDirectory: true) },
            tinyASRLanguages: { _ in "ms,ar" },
            languageHints: { ["en"] },
            promptTerms: { [] }
        )
        let finalized = expectation(description: "finalized")
        client.onFinalized = { finalized.fulfill() }
        client.connect()
        client.sendAudio(Data(repeating: 0, count: 3_200))
        client.sendFinalize()
        wait(for: [finalized], timeout: 2)
        XCTAssertEqual(engine.languages, ["ms,ar"])
    }
}

private final class StubEngine: LocalTranscriptionEngine, @unchecked Sendable {
    private let result: String
    private let lock = NSLock()
    private var _releases = 0
    private var _languages: [String?] = []

    init(_ result: String) { self.result = result }

    var releases: Int { lock.withLock { _releases } }
    var languages: [String?] { lock.withLock { _languages } }

    func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        lock.withLock { _languages.append(language) }
        return result
    }
    func prepare(modelFolder: URL) async {}
    func releaseModel() async { lock.withLock { _releases += 1 } }
}

#if TYPESTER_TINYASR
final class TinyASREngineTests: XCTestCase {
    func testMissingAndDamagedPacksFailCleanly() async throws {
        let folder = makeTemporaryDirectory("tinyasr-pack")
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = TinyASREngine()
        await assertFails(engine, folder, .noModelInstalled)

        for name in [TinyASRCatalog.modelFileName, TinyASRCatalog.voiceDetectorFileName] {
            try Data("not a model, but long enough".utf8).write(to: folder.appendingPathComponent(name))
        }
        await assertFails(engine, folder, .engine(Gunzip.Failure().localizedDescription))
    }

    /// Real speech through a real pack. Set ALIR_TINYASR_PACK to an installed
    /// pack folder, ALIR_TINYASR_PCM to 16 kHz mono float32 samples,
    /// ALIR_TINYASR_LANG to the language and ALIR_TINYASR_EXPECT to the text.
    func testTranscribesRealSpeech() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["ALIR_TINYASR_PACK"], let pcm = env["ALIR_TINYASR_PCM"],
              let language = env["ALIR_TINYASR_LANG"], let expected = env["ALIR_TINYASR_EXPECT"] else {
            throw XCTSkip("needs a downloaded pack")
        }
        let folder = URL(fileURLWithPath: pack, isDirectory: true)
        let samples = try Data(contentsOf: URL(fileURLWithPath: pcm)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let engine = TinyASREngine()
        await engine.prepare(modelFolder: folder)
        let text = try await engine.transcribe(samples: samples, language: language, prompt: "Alir, Nuha Edu", modelFolder: folder)
        XCTAssertEqual(text, expected)
        let silence = try await engine.transcribe(samples: [Float](repeating: 0, count: 32_000), language: language, prompt: nil, modelFolder: folder)
        XCTAssertEqual(silence, "")
        do {
            _ = try await engine.transcribe(samples: samples, language: nil, prompt: nil, modelFolder: folder)
            XCTFail("TinyASR needs a language")
        } catch is LocalTranscriptionError {}
        await engine.releaseModel()
    }

    /// The detector as shipped knows every language Alir offers.
    func testDetectorKnowsEveryLanguage() throws {
        guard let pack = ProcessInfo.processInfo.environment["ALIR_TINYASR_PACK"] else { throw XCTSkip("needs a downloaded pack") }
        let vad = try Gunzip.unpack(Data(contentsOf: URL(fileURLWithPath: pack).appendingPathComponent(TinyASRCatalog.voiceDetectorFileName)))
        XCTAssertThrowsError(try TinyASRLanguageDetector(file: nil, voiceDetector: vad, threads: 1))
        let detector = try TinyASRLanguageDetector(file: TinyASRLanguageDetector.bundledFile, voiceDetector: vad, threads: 2)
        for language in TinyASRCatalog.languages {
            XCTAssertTrue(detector.classes.contains(TinyASRCatalog.spokenLanguage(ofCode: language.code)), language.code)
        }
    }

    private func assertFails(_ engine: TinyASREngine, _ folder: URL, _ expected: LocalTranscriptionError) async {
        do {
            _ = try await engine.transcribe(samples: [0.1], language: "id", prompt: nil, modelFolder: folder)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? LocalTranscriptionError, expected)
        }
    }
}
#endif
