# Audier

[![CI](https://github.com/Developer1010x/audiobook-reader/actions/workflows/ci.yml/badge.svg)](https://github.com/Developer1010x/audiobook-reader/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/Developer1010x/audiobook-reader)](https://github.com/Developer1010x/audiobook-reader/releases/latest) [![License: MIT](https://img.shields.io/badge/License-MIT-2EA44F)](LICENSE) ![Platforms: Linux | macOS | Windows](https://img.shields.io/badge/Flutter-Linux_%7C_macOS_%7C_Windows-02569B?logo=flutter&logoColor=white)

**A private, local-first reader and audiobook player for the books you already own.**

Open any PDF, EPUB, Markdown or text file. Read it on screen, have it read aloud (in a
natural voice), OCR scanned PDF pages, and — when you ask — get study aids from a local or cloud model.

Your books are read where they sit. Nothing is copied, uploaded or modified, and nothing
reaches a third party unless you name a cloud provider yourself.

```bash
cd app && flutter run -d linux     # or -d macos, -d windows
```

---

## Why this exists

Every reader app wants your library in its cloud. This one is built the other way around:
the library stays a folder on your disk, speech and OCR run as local processes, and the AI
layer defaults to a model on your own machine. The cloud is one clearly marked door, not
the floor you are standing on.

That constraint drives the whole design — see [The privacy boundary](#the-privacy-boundary).

---

## What it does

| | |
|---|---|
| **Reads four formats** | PDF with real page rendering, EPUB parsed from the OPF spine, and Markdown and plain text shown as written (Markdown notation is not rendered). The last three get synthetic pages, so page numbers, resume and page ranges work as they do for PDF |
| **Reads aloud** | Neural speech through Piper, synthesised a few chunks ahead so playback starts before the whole page is ready. Without Piper: espeak-ng via speech-dispatcher on Linux, the system voice on macOS and Windows |
| **Follows along** | With Piper, sentence-level highlighting with auto-scroll. Tap a sentence to start reading from it |
| **Handles scanned books** | PDF pages with no embedded text are OCRed with Tesseract and the result is cached |
| **Controls playback** | Tray menu on desktop, media keys on Linux (MPRIS), a sleep timer (duration, end of page or end of chapter, with a fade) and a Car Mode with six large controls |
| **Studies with you** | Five AI modes — summary, learning, interview prep, flashcards, key terms — over four output lengths and nine providers, with streamed and cached answers |
| **Remembers** | Bookmarks and saved highlights with notes (copy them out as Markdown), resume position per book, reading streaks and a 14-day sparkline |
| **Organises** | Folder tree, search, favourites, "Continue reading" and suggested books; the library rescans when files change |
| **Exports audiobooks** | A book to one `.m4b` with chapter markers, rendered by Piper and encoded by ffmpeg |
| **Fixes pronunciation** | A list of names and terms the voice gets wrong, applied to book read-aloud and export |
| **Keyboard on desktop** | Space play/pause, Shift+Space pause after the sentence, ←/→ sentence, ↑/↓ speed, PgUp/PgDn page, ⌘/Ctrl+B bookmark, ⌘/Ctrl+F search (PDF), Esc back |
| **Plays your own audio** | Background audio from a folder, or control of other media players (Linux) |

The **AI assist** button is on every book and does nothing until you use it. A local text
classifier guesses what each book is, which only affects what is recommended.

---

## The privacy boundary

**Always local** — library scanning, PDF rendering, EPUB parsing, text extraction, OCR,
speech synthesis, covers, bookmarks, reading stats, and the Ollama model.

**The one crossing for book text** — choosing a cloud provider sends the page range you
selected to that provider. It is never implicit:

- it requires both an explicit provider choice **and** a stored API key;
- the AI panel names the destination before you send, and shows the character count once
  the request starts;
- an unknown or corrupt provider setting falls back to Ollama, never to a cloud provider;
- **Auto** uses AI on this computer when there is any; before using a cloud provider it
  needs a saved key and asks the first time;
- questions about a book are searched for locally, so only the matching passages are sent;
- a failing local model raises an error instead of quietly rerouting your book.

API keys are entered in Settings and kept in the platform's secure store (through
`flutter_secure_storage`), never in preferences and never in a file in this repository.
`.gitignore` blocks the common book formats and WAV, MP3 and OGG audio, so an accidental
`git add .` is unlikely to leak a library. It does not block `.md` books or `.m4b` exports.

---

## Install

### Download

The [latest release](https://github.com/Developer1010x/audiobook-reader/releases/latest)
checked on 10 December 2026 is v1.0.0, which has **Linux x86_64 only**: `.AppImage`, `.deb`
and `.tar.gz`. It is older than the source, so some features above may be missing from it.

The release workflow is also set up to build the following on the next `v*` tag. Until
such a release is published, macOS and Windows users need to run from source.

| Platform | File | Notes |
|---|---|---|
| macOS 12+ | `.dmg` | Not notarised: on first launch use System Settings → Privacy & Security → Open Anyway |
| Windows | `.zip` | Not signed: SmartScreen → More info → Run anyway |

On first launch, pick your library folder. It is scanned recursively and never written to.

### Run from source

```bash
cd app
flutter pub get
flutter run -d linux        # or: -d macos, -d windows
```

Use Flutter 3.41.6, the version CI pins (see `.github/workflows/ci.yml` for why).

### Build a desktop binary

```bash
cd app
flutter build linux --release     # → build/linux/x64/release/bundle
flutter build macos --release     # → build/macos/Build/Products/Release/Audier.app
flutter build windows --release   # → build/windows/x64/runner/Release
```

Linux build packages (the list CI installs):

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  libsecret-1-dev libjsoncpp-dev libayatana-appindicator3-dev lld
```

macOS needs Xcode and CocoaPods; Windows needs Visual Studio with the C++ desktop workload.

Draft packaging manifests for **Flatpak** and **Snap** live in `app/packaging/` and
`app/snap/`. Neither is built by CI, and the Flatpak manifest still has placeholder
checksums and sources, so it does not build as it stands.

### Optional engines

Each of these is optional. When a feature needs something that is missing, the app generally
says what to install.

The commands below are for Linux. On Windows, the Piper commands are in
`app/lib/services/speech/piper_tts.dart` and are shown if you try to export without Piper. On
macOS read-aloud uses the system voice until you get the natural one in Settings; the
source notes that the pip build could not run there when checked on 27 November 2026. For
audiobook export install ffmpeg. For OCR use `brew install tesseract` (macOS) or
`winget install UB-Mannheim.TesseractOCR` (Windows), and get Ollama from
[ollama.com](https://ollama.com).

```bash
# Best voice: Settings → Read-aloud → Get the natural voice (all platforms).
# Piper, below, is an alternative.
uv venv ~/.local/share/piper-venv
VIRTUAL_ENV=~/.local/share/piper-venv uv pip install piper-tts
mkdir -p ~/.local/share/piper-voices && cd ~/.local/share/piper-voices
~/.local/share/piper-venv/bin/python -m piper.download_voices en_US-lessac-medium

sudo apt install tesseract-ocr                      # OCR for scanned pages
curl -fsSL https://ollama.com/install.sh | sh       # local LLM; keeps text on-device
ollama pull qwen2.5:1.5b
```

---

## Architecture

Four layers, dependencies running downwards. A service never imports a screen.

```
┌─ 1 · UI ───────────────────────────────────────────────────────────┐
│  library · reader · text_reader · car_mode · settings · sheets      │
└────────────────────────────┬───────────────────────────────────────┘
                             │
┌─ 2 · Models ───────────────▼───────────────────────────────────────┐
│  book · library_node · bookmark · annotation                        │
└────────────────────────────┬───────────────────────────────────────┘
                             │
┌─ 3 · Services ─────────────▼───────────────────────────────────────┐
│  library · library_watcher · reader · text_document · chapter_index │
│  classifier ← decides which books are offered AI                    │
│  tts → piper · ocr · cover · audiobook_exporter · recommender       │
│  sleep_timer · wakeful · media_player · mpris · tray                │
│  settings · stats · theme · concurrency · runtime_env               │
│  llm/ provider · ai_mode · summary_length · summariser · cache      │
└────────────────────────────┬───────────────────────────────────────┘
                             │
┌─ 4 · Outside ──────────────▼───────────────────────────────────────┐
│  pdfrx (in-process)                                                 │
│  piper · tesseract · ffmpeg · ollama   (local processes)            │
│  gemini · groq · openrouter · together · huggingface     (HTTPS)    │
└─────────────────────────────────────────────────────────────────────┘
```

Four rules hold the design together:

**Metadata only.** A `Book` carries a path, never content — so scanning a large library
never opens a file.

**Format stops at the reader.** Speech, bookmarks, stats and AI work from plain strings and
page numbers, whichever reader produced them.

**Never fall back to the cloud.** A dead local model is an error; it never reroutes to a
cloud provider.

**Cache derived work.** Covers, OCR text, summaries and classifications are stored outside
the library, which is treated as read-only.

### The chunking problem

Every model has a finite context window, and sending a whole chapter in one request may
**not fail loudly** — the model sees part of it and answers confidently about text it never
read. For a study tool that is the worst possible failure mode.

So the summariser estimates the size against each provider's budget, and when the text does
not fit it map-reduces: each chunk is condensed to notes, then the notes are summarised
into the answer. Chunks split on paragraph or sentence boundaries where it can, with
400 characters of overlap, so an idea spanning a boundary survives on one side.

> Ollama's default context can be much smaller than what a model supports, so the app
> sends `options.num_ctx` explicitly.

---

## Testing

```bash
cd app && flutter test --concurrency=1
```

The Flutter suite has **332 tests in 36 files**. Three skip
themselves where the host lacks what they need: two wakelock tests need macOS, and one
export test needs ffmpeg and ffprobe. Use `--concurrency=1`; the CI configuration notes
that the parallel runner deadlocks on this suite.

The Python prototype has a further 19 tests in `prototype/tests/`; the reader tests need PyMuPDF.

---

## Repository layout

```
app/            The Flutter application — this is the product
  lib/          main.dart · core/ · models/ · services/ · ui/
  test/         29 test files, laid out like lib/
  packaging/    Flatpak manifest, desktop entry, AppStream metainfo
  snap/         snapcraft.yaml
  README.md     Technical reference — data flows, provider matrix, toolchain notes
docs/           Requirements, design and the icon
prototype/      Superseded Python CLI prototype, kept for reference
```

---

## Documentation

- [Requirements](docs/REQUIREMENTS.md) — purpose, users, functional and non-functional requirements, scope
- [Design](docs/DESIGN.md) — data flow, module responsibilities, decisions and trade-offs
- [Technical reference](app/README.md) — data flows, the AI layer, building and testing

---

## Providers

| Provider | Local | Context (declared) | Key |
|---|---|---|---|
| Ollama | ✅ | 8,192 (`num_ctx` sent) | none |
| My own AI server (LM Studio, llama.cpp…) | ✅ on this computer | 8,192 | none |
| Anthropic Claude | ☁️ | 120,000 | `ANTHROPIC_API_KEY` |
| OpenAI | ☁️ | 120,000 | `OPENAI_API_KEY` |
| Google Gemini | ☁️ | 120,000 | `GEMINI_API_KEY` |
| Groq | ☁️ | 32,000 | `GROQ_API_KEY` |
| OpenRouter | ☁️ | 32,000 | `OPENROUTER_API_KEY` |
| Together AI | ☁️ | 32,000 | `TOGETHER_API_KEY` |
| Hugging Face | ☁️ | 16,000 | `HF_TOKEN` |

"Key" is the name the key is filed under in the secure store; the app does not read it from
environment variables. Groq, OpenRouter, Together AI and Hugging Face share one
OpenAI-compatible implementation. Temperature is 0.3 throughout — summarising should be
faithful, not creative.

---

## Known limitations

- **No mobile app.** The repository has no Android or iOS target. Piper, Tesseract and
  Ollama are run as local programs, so a phone port would need other solutions for them.
- **Markdown books are shown as raw text** (`## Heading` appears literally). Only AI answers
  are rendered.
- **Follow-along highlighting needs Piper**, and is sentence-level, not word-level.
- **Saved highlights are listed, not painted** on the page.
- **Continuous read-aloud stops at a scanned page** that has not been OCRed yet; press Play
  to OCR and read it.
- **Media keys work on Linux only** (MPRIS).
- **Night mode inverts photographs** along with text (PDF).
- **Duplicate titles look alike** in shelves.

---

## Licence

The source is MIT licensed (see LICENSE). Downloadable builds that include the natural
voice also contain espeak-ng, so they are distributed under GPL-3: see
[the notice](app/assets/licenses/NOTICE.md). No book content is included in this repository.

---

Built by **S. Prajwall Narayana** · [Portfolio](https://sprajwallnarayana.vercel.app) · [GitHub](https://github.com/Developer1010x)
