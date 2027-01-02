# TinyASR in the Local provider

Status: approved 2026-12-31.

## Intent

Let people dictate on this Mac with TinyASR (Telegram, Apache 2.0) and choose
the language they speak. Packs are 30-40 MB each and run on the CPU.

## Goals

- TinyASR is a third engine of the Local provider, next to WhisperKit and whisper.cpp.
- The user picks a language; Alir works out which pack to download.
- An installed language can be switched from the menu bar.
- Dictionary terms bias recognition.

## Non-goals

- Automatic language detection (tinylid).
- Live text while speaking: Local stays "text after you stop".
- Mixed-language dictation: TinyASR takes exactly one language per recognition.

## Constraints

- macOS 13, Apple Silicon and Intel. Linked statically (library validation
  refuses embedded dylibs with the self-signed identity).
- Source comes from the GitHub repository at a pinned commit, not crates.io,
  whose package was reported as still GPL-3.0.
- Alir still builds without the library; TinyASR is then unavailable.
- Downloads are pinned to a Hugging Face revision and checked by SHA-256.

## Approaches

1. **Third engine inside Local (chosen).** Reuses the download store, the router and the batch client.
2. Separate provider. More visible, but duplicates download and model management.
3. One model row per pack. No new UI, but 38 rows bury the Whisper models.

## Decisions

- The TinyASR language is its own setting, separate from `languageHints`,
  which is multi-select and belongs to the cloud providers.
- TinyASR is not ranked by `LocalModelRecommender`; it has its own group in Settings -> Models.
- Release builds need a Rust toolchain.

## Update 2027-01-02: several languages at once

Replaces "one active language" above. Approved after a trial on synthetic speech.

- **Why:** the user alternates between languages (Indonesian, English, Arabic) and had to switch packs by hand.
- **Settings:** TinyASR is one model with a checklist of languages. At least one stays checked. Variants that sound the same (`ar`, `ar-EG`) replace each other, because the detector cannot tell them apart.
- **Recognition** (`TinyASRLanguageSwitching`): cut at pauses of 0.36 s or more, ask tinylid for each piece how likely the checked languages are relative to each other, choose the likeliest sequence with a cost for every switch, and recognize neighbouring pieces in the same language in one go. A dictation in one language is therefore handled as before.
- **Unclear pieces** ("Halo") follow their neighbours, else the language the last dictation ended in.
- **Detector file:** shipped in the app (3.9 MB), pinned and checksummed in `scripts/build-tinyasr.sh`. If it is missing, dictation continues in the last language.
- **Coming from 1.29:** the main language of every downloaded pack (or the one picked in it) is checked, the active pack's first.
- **Limits:** no switch inside a sentence without a pause; about 140 MB of memory per loaded pack.
