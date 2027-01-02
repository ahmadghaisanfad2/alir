import SwiftUI
import TypesterCore

/// TinyASR in Settings → Models: pick the language you speak, and get the
/// small pack that knows it. Packs already on this Mac are listed below.
struct TinyASRGroup: View {
    @ObservedObject var store: LocalModelStore = .shared
    let onDelete: (LocalModel) -> Void

    /// The language shown in the picker. Its pack may not be installed yet.
    @State private var shownCode: String?

    private var shown: TinyASRLanguage? {
        shownCode.flatMap(TinyASRCatalog.language(code:)) ?? store.activePackLanguage
    }

    var body: some View {
        SettingsGroup(
            "TinyASR",
            footer: "Small models by Telegram that run on any Mac. Each dictation is in the one language you pick; English words in between are usually kept. For several languages at once, use a Whisper model. Very short dictations of a word or two are less reliable.",
            anchor: .tinyASR
        ) {
            if !TinyASRRuntime.isAvailable {
                SettingsCardContent(showsDivider: true) {
                    InlineNote(text: TinyASRRuntime.unavailableMessage, tone: .warning)
                }
            }

            SettingsRow(
                "Language",
                subtitle: "The language you speak when you dictate.",
                systemImage: "globe"
            ) {
                languagePicker
            }

            let packs = visiblePacks
            ForEach(packs) { pack in
                TinyASRPackRow(
                    pack: pack,
                    store: store,
                    showsDivider: pack.id != packs.last?.id,
                    onDelete: { onDelete(pack) }
                )
            }
        }
        .onAppear(perform: showInitialLanguage)
        // Also changed from the menu bar.
        .onChangeCompat(of: store.activePackLanguage) { language in
            if let language { shownCode = language.code }
        }
    }

    private var languagePicker: some View {
        let installed = store.installedPackLanguages
        let others = TinyASRCatalog.languages.filter { !installed.contains($0) }
        return Picker("Language", selection: Binding(
            get: { shown?.code ?? "" },
            set: { code in
                guard let language = TinyASRCatalog.language(code: code) else { return }
                shownCode = code
                store.pickLanguage(language)
            }
        )) {
            if !installed.isEmpty {
                Section("On this Mac") { options(installed) }
            }
            Section(installed.isEmpty ? "Languages" : "More languages") { options(others) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }

    private func options(_ languages: [TinyASRLanguage]) -> some View {
        ForEach(languages) { language in
            Text("\(language.flag) \(language.name)").tag(language.code)
        }
    }

    /// The shown language's pack first, then the others on this Mac, including
    /// ones still downloading.
    private var visiblePacks: [LocalModel] {
        let shownPack = shown?.packID
        return TinyASRCatalog.packs.filter { $0.id == shownPack }
            + TinyASRCatalog.packs.filter { $0.id != shownPack && store.state(for: $0.id) != .notInstalled }
    }

    private func showInitialLanguage() {
        guard shownCode == nil else { return }
        if let current = store.activePackLanguage ?? store.installedPackLanguages.first {
            shownCode = store.language(inPack: current.packID)?.code
            return
        }
        guard let suggested = TinyASRCatalog.language(matching: Locale.preferredLanguages)
            ?? TinyASRCatalog.language(code: "en") else { return }
        // Remembered now, so the pack uses the language shown here even when
        // the user downloads it without touching the picker.
        if store.packLanguages[suggested.packID] == nil {
            store.pickLanguage(suggested)
        }
        shownCode = store.language(inPack: suggested.packID)?.code
    }
}

/// One language pack: what it covers, and get / use / delete.
private struct TinyASRPackRow: View {
    let pack: LocalModel
    @ObservedObject var store: LocalModelStore
    let showsDivider: Bool
    let onDelete: () -> Void

    private var state: LocalModelInstallState { store.state(for: pack.id) }
    private var isActive: Bool { store.activeModelID == pack.id }

    var body: some View {
        SettingsRow(
            pack.languageSummary,
            subtitle: subtitle,
            systemImage: "waveform",
            showsDivider: showsDivider
        ) {
            HStack(spacing: 8) {
                switch state {
                case .installed:
                    if isActive {
                        SettingsBadge(text: "In use", tint: Codex.green)
                    } else {
                        Button("Use") { store.setActive(pack.id) }
                            .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                            .accessibilityLabel("Use \(pack.name)")
                    }
                    Button("Delete…", action: onDelete)
                        .buttonStyle(TactileButtonStyle(kind: .destructive, compact: true))
                        .accessibilityLabel("Delete \(pack.name)")
                case .paused, .failed:
                    Button("Discard") { store.discardPartial(pack.id) }
                        .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                        .help("Delete the partly downloaded files")
                case .notInstalled, .downloading:
                    EmptyView()
                }
                LocalModelDownloadButton(model: pack, store: store)
                    .disabled(!TinyASRRuntime.isAvailable && !state.isInstalled)
            }
        }
    }

    private var subtitle: String {
        switch state {
        case .notInstalled:
            let language = store.language(inPack: pack.id)?.name ?? pack.languageSummary
            return "Download this pack to dictate in \(language)"
        case .downloading(let progress):
            return progress.isVerifying ? "Verifying…" : "Downloading \(amount(progress))"
        case .paused(let progress):
            return "Paused at \(amount(progress))"
        case .failed(let message, _):
            return message
        case .installed(let size):
            let language = store.language(inPack: pack.id)?.name ?? pack.languageSummary
            return "Transcribes in \(language) · \(LocalModelRecommender.formatBytes(size)) on disk"
        }
    }

    private func amount(_ progress: LocalModelDownloadProgress) -> String {
        "\(LocalModelRecommender.formatBytes(progress.completedBytes)) of \(LocalModelRecommender.formatBytes(progress.totalBytes))"
    }
}
