import Foundation

/// Sends each Local transcription to the engine that can run the model:
/// WhisperKit for Whisper catalog models (a folder of Core ML bundles),
/// TinyASR for its language packs (also folders), whisper.cpp for a ggml
/// `.bin` file the user added. When the model moves from one engine to
/// another, the engine no longer in use lets go of its model.
public actor LocalTranscriptionRouter: LocalTranscriptionEngine {
    public enum Kind: Equatable, Sendable {
        case whisperKit
        case whisperCpp
        case tinyASR
    }

    public static let shared = LocalTranscriptionRouter(
        whisperKit: WhisperKitEngine.shared,
        whisperCpp: WhisperCppRuntime.engine,
        tinyASR: TinyASRRuntime.engine
    )

    private let whisperKit: LocalTranscriptionEngine
    /// nil when this build has no whisper.cpp.
    private let whisperCpp: LocalTranscriptionEngine?
    /// nil when this build has no TinyASR.
    private let tinyASR: LocalTranscriptionEngine?
    private var lastKind: Kind?

    public init(
        whisperKit: LocalTranscriptionEngine,
        whisperCpp: LocalTranscriptionEngine?,
        tinyASR: LocalTranscriptionEngine? = nil
    ) {
        self.whisperKit = whisperKit
        self.whisperCpp = whisperCpp
        self.tinyASR = tinyASR
    }

    /// A folder named after a TinyASR pack is that pack, any other folder a
    /// WhisperKit model, and a file a whisper.cpp model. Asks the disk first,
    /// so a folder URL without a trailing slash still counts as a folder; a
    /// missing location falls back to how the URL was written.
    public static func kind(for location: URL) -> Kind {
        if TinyASRCatalog.isPack(location.lastPathComponent) { return .tinyASR }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: location.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue ? .whisperKit : .whisperCpp
        }
        return location.hasDirectoryPath ? .whisperKit : .whisperCpp
    }

    public func prepare(modelFolder: URL) async {
        await prepare(modelFolder: modelFolder, language: nil)
    }

    public func prepare(modelFolder: URL, language: String?) async {
        guard let engine = try? await engine(for: modelFolder) else { return }
        await engine.prepare(modelFolder: modelFolder, language: language)
    }

    public func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        let engine = try await engine(for: modelFolder)
        return try await engine.transcribe(samples: samples, language: language, prompt: prompt, modelFolder: modelFolder)
    }

    public func releaseModel() async {
        await whisperKit.releaseModel()
        await whisperCpp?.releaseModel()
        await tinyASR?.releaseModel()
        lastKind = nil
    }

    private func engine(for location: URL) async throws -> LocalTranscriptionEngine {
        let kind = Self.kind(for: location)
        guard let next = engine(of: kind) else {
            throw LocalTranscriptionError.engine(
                kind == .tinyASR ? TinyASRRuntime.unavailableMessage : WhisperCppRuntime.unavailableMessage
            )
        }
        let previous = lastKind
        lastKind = kind
        if let previous, previous != kind {
            await engine(of: previous)?.releaseModel()
        }
        return next
    }

    private func engine(of kind: Kind) -> LocalTranscriptionEngine? {
        switch kind {
        case .whisperKit: return whisperKit
        case .whisperCpp: return whisperCpp
        case .tinyASR: return tinyASR
        }
    }
}

/// Whether this build carries whisper.cpp (see `scripts/build-llama.sh`).
public enum WhisperCppRuntime {
    public static var isAvailable: Bool { engine != nil }

    public static let unavailableMessage = "This build of Alir was made without whisper.cpp, so it cannot run ggml model files."

    public static var engine: LocalTranscriptionEngine? {
        #if TYPESTER_WHISPERCPP
        return WhisperCppEngine.shared
        #else
        return nil
        #endif
    }
}
