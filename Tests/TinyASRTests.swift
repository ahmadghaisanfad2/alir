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

    func testPickedLanguageIsUsedAndRemembered() async throws {
        let store = makeStore()
        // Picked before the download finishes, as in Settings.
        store.pickLanguage(try language("ms"))
        await install(store, indonesian)
        XCTAssertEqual(store.activePackLanguage?.code, "ms")
        let folder = try XCTUnwrap(store.activeModelFolder)
        XCTAssertEqual(store.packLanguageCode(forModelAt: folder), "ms")

        let relaunched = makeStore()
        XCTAssertEqual(relaunched.activePackLanguage?.code, "ms")
        XCTAssertEqual(relaunched.packLanguageCode(forModelAt: folder), "ms")
    }

    func testAPackStartsWithItsMainLanguage() async {
        let store = makeStore()
        await install(store, indonesian)
        XCTAssertEqual(store.activePackLanguage?.code, "id")
        XCTAssertEqual(store.installedPackLanguages.map(\.code), ["id", "ms"])
    }

    func testLookingAtAnUninstalledLanguageLeavesDictationAlone() async throws {
        let store = makeStore()
        await install(store, indonesian)
        store.pickLanguage(try language("ar"))
        XCTAssertEqual(store.activeModelID, indonesian.model.id)
        XCTAssertEqual(store.activePackLanguage?.code, "id")
    }

    func testPickingAnInstalledLanguageSwitchesPacks() async throws {
        let store = makeStore()
        await install(store, indonesian)
        await install(store, arabic)
        XCTAssertEqual(store.activePackLanguage?.code, "id", "a second download does not take over")
        store.pickLanguage(try language("ar-EG"))
        XCTAssertEqual(store.activeModelID, arabic.model.id)
        XCTAssertEqual(store.activePackLanguage?.code, "ar-EG")
        store.pickLanguage(try language("ms"))
        XCTAssertEqual(store.activePackLanguage?.code, "ms")
    }

    func testALanguagePickedBeforeItsDownloadIsUsedOnceInstalled() async throws {
        let store = makeStore()
        await install(store, indonesian)
        store.pickLanguage(try language("ar-EG"))
        XCTAssertEqual(store.activePackLanguage?.code, "id")
        await install(store, arabic)
        XCTAssertEqual(store.activePackLanguage?.code, "ar-EG")
    }

    func testReturningToAnotherLanguageCancelsTheSwitch() async throws {
        let store = makeStore()
        await install(store, indonesian)
        store.pickLanguage(try language("ar"))
        store.pickLanguage(try language("ms"))
        await install(store, arabic)
        XCTAssertEqual(store.activePackLanguage?.code, "ms")
    }

    func testPickingALanguageDoesNotReplaceWhisper() async throws {
        let store = makeStore()
        await install(store, whisper)
        await install(store, indonesian)
        store.pickLanguage(try language("ms"))
        XCTAssertEqual(store.activeModelID, whisper.model.id)
        XCTAssertNil(store.activePackLanguage)
        XCTAssertNil(store.packLanguageCode(forModelAt: try XCTUnwrap(store.activeModelFolder)))
        store.setActive(indonesian.model.id)
        XCTAssertEqual(store.activePackLanguage?.code, "ms")
    }

    func testDeletingAPackPrefersAMultilingualModelOverAnotherLanguage() async {
        let store = makeStore()
        await install(store, indonesian)
        await install(store, arabic)
        await install(store, whisper)
        store.delete(indonesian.model.id)
        XCTAssertEqual(store.activeModelID, whisper.model.id)
        store.delete(whisper.model.id)
        XCTAssertEqual(store.activeModelID, arabic.model.id)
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

    func testClientSendsThePackLanguageNotTheHints() {
        let engine = StubEngine("halo")
        let client = LocalWhisperClient(
            engine: engine,
            modelFolder: { URL(fileURLWithPath: "/nope/tinyasr-id-ms", isDirectory: true) },
            packLanguage: { _ in "ms" },
            languageHints: { ["en"] },
            promptTerms: { [] }
        )
        let finalized = expectation(description: "finalized")
        client.onFinalized = { finalized.fulfill() }
        client.connect()
        client.sendAudio(Data(repeating: 0, count: 3_200))
        client.sendFinalize()
        wait(for: [finalized], timeout: 2)
        XCTAssertEqual(engine.languages, ["ms"])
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
