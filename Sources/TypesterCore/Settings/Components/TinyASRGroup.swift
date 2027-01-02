import SwiftUI
import TypesterCore

/// TinyASR in Settings → Models: check the languages you speak, and Alir gets
/// the small packs that know them. Packs on this Mac are listed below.
struct TinyASRGroup: View {
    @ObservedObject var store: LocalModelStore = .shared
    let onDelete: (LocalModel) -> Void

    var body: some View {
        SettingsGroup(
            "TinyASR",
            footer: "Small models by Telegram that run on any Mac. With several languages checked, Alir tells them apart each time you pause, so switch languages between sentences. English words inside a sentence are usually kept. Check only languages you speak; very short dictations of a word or two are less reliable.",
            anchor: .tinyASR
        ) {
            if !TinyASRRuntime.isAvailable {
                SettingsCardContent(showsDivider: true) {
                    InlineNote(text: TinyASRRuntime.unavailableMessage, tone: .warning)
                }
            }

            let packs = visiblePacks
            SettingsRow(
                "Languages",
                subtitle: "Check every language you dictate in. Each pack is about 35 MB.",
                systemImage: "globe",
                showsDivider: !packs.isEmpty || canSwitchToTinyASR
            ) {
                TinyASRLanguageMenu(store: store, offersDownloads: TinyASRRuntime.isAvailable)
            }

            if canSwitchToTinyASR, let pack = store.installedTinyASRLanguages.first?.packID {
                SettingsRow(
                    "TinyASR is not in use",
                    subtitle: store.activeModelName.map { "Local transcription uses \($0)." },
                    systemImage: "arrow.triangle.swap",
                    showsDivider: !packs.isEmpty
                ) {
                    Button("Use TinyASR") { store.setActive(store.tinyASRLanguages.first?.packID ?? pack) }
                        .buttonStyle(.pillProminent)
                }
            }

            ForEach(packs) { pack in
                TinyASRPackRow(
                    pack: pack,
                    store: store,
                    showsDivider: pack.id != packs.last?.id,
                    onDelete: { onDelete(pack) }
                )
            }
        }
    }

    private var canSwitchToTinyASR: Bool {
        TinyASRRuntime.isAvailable && !store.isTinyASRActive && !store.installedTinyASRLanguages.isEmpty
    }

    /// Packs on this Mac, downloading, or waiting for a retry.
    private var visiblePacks: [LocalModel] {
        TinyASRCatalog.packs.filter { store.state(for: $0.id) != .notInstalled }
    }
}

/// The languages TinyASR listens for, as a menu of checkmarks.
struct TinyASRLanguageMenu: View {
    @ObservedObject var store: LocalModelStore
    /// Also lists languages that are not on this Mac; checking one downloads it.
    let offersDownloads: Bool

    var body: some View {
        let installed = store.installedTinyASRLanguages
        Menu {
            if !installed.isEmpty {
                Section("On this Mac") { toggles(installed) }
            }
            if offersDownloads {
                Section(installed.isEmpty ? "Languages" : "Download") {
                    toggles(TinyASRCatalog.languages.filter { !installed.contains($0) })
                }
            }
        } label: {
            Text(summary)
        }
        .fixedSize()
        .accessibilityLabel("TinyASR languages")
        .accessibilityValue(summary)
    }

    private func toggles(_ languages: [TinyASRLanguage]) -> some View {
        ForEach(languages) { language in
            Toggle("\(language.flag) \(language.name)", isOn: Binding(
                get: { store.pickedTinyASRCodes.contains(language.code) },
                set: { setPicked(language, $0) }
            ))
            // One has to stay; unchecking it would leave nothing to listen for.
            .disabled(store.tinyASRLanguages == [language])
        }
    }

    private func setPicked(_ language: TinyASRLanguage, _ picked: Bool) {
        store.setTinyASRLanguage(language, picked: picked)
        if picked { store.install(language.packID) }
    }

    private var summary: String {
        let names = store.tinyASRLanguages.map(\.name)
        guard !names.isEmpty else { return "Choose…" }
        let list = names.joined(separator: ", ")
        return names.count == 1 || list.count <= 32 ? list : "\(names.count) languages"
    }
}

/// One language pack: what it is used for, its download, and delete.
private struct TinyASRPackRow: View {
    let pack: LocalModel
    @ObservedObject var store: LocalModelStore
    let showsDivider: Bool
    let onDelete: () -> Void

    private var state: LocalModelInstallState { store.state(for: pack.id) }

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
                    if store.isTinyASRActive, !pickedNames.isEmpty {
                        SettingsBadge(text: "In use", tint: Codex.green)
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

    /// Languages of this pack the user checked.
    private var pickedNames: [String] {
        TinyASRCatalog.languages(inPack: pack.id)
            .filter { store.pickedTinyASRCodes.contains($0.code) }
            .map(\.name)
    }

    private var subtitle: String {
        switch state {
        case .notInstalled:
            return ""
        case .downloading(let progress):
            return progress.isVerifying ? "Verifying…" : "Downloading \(amount(progress))"
        case .paused(let progress):
            return "Paused at \(amount(progress))"
        case .failed(let message, _):
            return message
        case .installed(let size):
            let use = pickedNames.isEmpty ? "No language checked" : "Checked: \(pickedNames.inWords)"
            return "\(use) · \(LocalModelRecommender.formatBytes(size)) on disk"
        }
    }

    private func amount(_ progress: LocalModelDownloadProgress) -> String {
        "\(LocalModelRecommender.formatBytes(progress.completedBytes)) of \(LocalModelRecommender.formatBytes(progress.totalBytes))"
    }
}
