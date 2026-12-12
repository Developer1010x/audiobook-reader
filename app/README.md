# audiobook-reader

The Flutter application behind Audier: a private, local-first reader over a
personal book library. Open any PDF, EPUB, Markdown or text file; read it on
screen, have it read aloud (in a neural voice with Piper), OCR scanned PDF pages,
and — only when you ask — get an AI summary from a local or
cloud model.

**Nothing about your library leaves the machine unless you explicitly choose a
cloud provider.** Books are read in place and never copied.

---

## Contents

- [Quick start](#quick-start)
- [Features](#features)
- [Architecture](#architecture)
- [The privacy boundary](#the-privacy-boundary)
- [Data flows](#data-flows)
- [The AI layer](#the-ai-layer)
- [External dependencies](#external-dependencies)
- [Building](#building)
- [Testing](#testing)
- [Configuration and storage](#configuration-and-storage)
- [Known limitations](#known-limitations)

---

## Quick start

```bash
cd app
flutter pub get
flutter run -d linux
```

Use Flutter 3.41.6, the version CI pins. `-d macos` and `-d windows` work in
place of `-d linux`. On first launch, choose your library folder. The app scans it
recursively for `.pdf`, `.epub`, `.txt` and `.md` files and never writes to it.

### Optional engines

Everything below is optional, and the commands are for Linux (see the
[root README](../README.md#optional-engines) for macOS and Windows). Audiobook
export also needs ffmpeg.

```bash
# Best voice: Settings → Read-aloud → Get the natural voice (all platforms).
# Piper, below, is an alternative.
uv venv ~/.local/share/piper-venv
VIRTUAL_ENV=~/.local/share/piper-venv uv pip install piper-tts
mkdir -p ~/.local/share/piper-voices && cd ~/.local/share/piper-voices
~/.local/share/piper-venv/bin/python -m piper.download_voices en_US-lessac-medium

# OCR for scanned pages
sudo apt install tesseract-ocr

# Local LLM (keeps book text on-device)
curl -fsSL https://ollama.com/install.sh | sh
ollama pull qwen2.5:1.5b

# Fallback voice if you skip Piper
sudo apt install speech-dispatcher speech-dispatcher-espeak-ng
```

---

## Features

### Library

- Recursive scan of a folder you choose; folder tree with breadcrumbs; rescans
  when files change
- Cover art rendered from each PDF's first page and cached; generated
  typographic covers for text formats
- Search across the whole library regardless of current folder, tolerant of
  `_`, `-` and space differences in filenames
- **Continue reading** shelf with progress, suggested books, favourites, sort by
  title / recency / size, grid and list views
- Reading stats: pages per day, streak, 14-day sparkline

### Reader (PDF)

Document outline, in-document text search with match navigation, zoom, page
jump, night mode, resume where you left off, bookmarks and highlights with notes,
voice choice.

### Reader (EPUB / Markdown / text)

Flowed text with adjustable size, EPUB chapter navigation, synthetic pagination
so page numbers, resume and page ranges work as they do for PDF. Markdown is
shown as raw text.

### Read-aloud

- Neural voice via Piper; otherwise espeak-ng (Linux) or the system voice
- **Pipelined playback** (Piper) — later chunks are synthesised while the current
  one plays
- **Follow-along highlighting** at sentence granularity (Piper)
- **Tap a sentence to start reading from there**
- Auto-advance to the next page
- Sleep timer, Car Mode, tray menu, Linux media keys, pronunciation list

### OCR

PDF pages with no embedded text are recognised with Tesseract from a render
2000 px wide (roughly 300 dpi on a typical page). Results are cached.

### Export

A book to one `.m4b` with chapter markers (Piper and ffmpeg).

### AI assist

Five modes — Summary, Learning, Interview, Flashcards, Key terms — across four
output lengths, over nine providers. See [The AI layer](#the-ai-layer).

---

## Architecture

Four layers (`ui/`, `services/`, `models/`, `core/`) with dependencies running
downwards, enforced by `test/architecture_test.dart`. The diagram, the
responsibility of each module and the design decisions are in
[`docs/DESIGN.md`](../docs/DESIGN.md).

---

## The privacy boundary

**Local, always:** library scanning, PDF rendering, EPUB parsing, text
extraction, OCR, speech synthesis, cover generation, bookmarks, reading stats,
and the Ollama model.

**The one crossing for book text:** selecting a cloud provider sends the chosen
page range to that provider. It is never implicit —

- it requires an explicit provider choice **and** a stored API key;
- the panel states the destination before sending, and shows the character count
  once the request starts;
- an unknown or corrupt provider setting falls back to **Ollama**, never a cloud
  provider;
- **Auto** uses AI on this computer when there is any; before using a cloud provider it
  needs a saved key and asks the first time;
- questions about a book are searched for locally, so only the matching passages are sent;
- a failing local model raises an error rather than rerouting.

API keys live in the platform secure store (through `flutter_secure_storage`),
never in preferences and never in a file in the repo.

---

## Data flows

**Opening the library**
`folder → library_service → Book[] → library_node → shelves + tree`
File sizes are read asynchronously with bounded concurrency.

**Reading aloud (Piper)**
`Book → reader → sentences → tts_service → piper → WAV → system audio player`
Each sentence is its own segment, which is what makes follow-along highlighting
possible. Other engines are handed the text in one piece.

**A scanned page**
`page → no embedded text → render → tesseract → cached text`
Extraction is always attempted first: it is instant and more accurate when real
text exists.

**AI assist**
`page range → text → summary cache → summariser → provider`

**EPUB**
`.epub → unzip → container.xml → OPF spine → XHTML → pages`
Parsed directly with `archive` + `html` + `xml`, to avoid a dependency that
conflicts with the PDF engine.

---

## The AI layer

### Modes

| Mode | Output |
|---|---|
| Summary | The gist in bullets |
| Learning | Core idea, concepts defined, an analogy, assumed knowledge |
| Interview | Q&A pairs, foundational → advanced |
| Flashcards | Front/back pairs for active recall |
| Key terms | Glossary as *this passage* uses each term |

### Lengths

`One line` (one sentence) · `Brief` (3 points) · `Standard` (about 5 key points
with detail) · `Detailed` (a sectioned breakdown).

Length is a separate axis from mode. `One line` deliberately overrides the mode's
shape — "one-line flashcards" is incoherent, so the length instruction wins. (When
the text has to be chunked, the mode's prompt is still included in the final
step.)

### Context handling and chunking

Every model has a finite context window. Sending a whole chapter in one request
may **not fail loudly** — the model sees only part of it and answers confidently
about text it never read. That is the worst possible failure mode for
a study tool.

`summariser.dart` therefore:

1. Estimates tokens (~3.6 chars/token) and compares against the provider's
   `inputCharBudget` — about 55 % of its context, leaving room for the prompt and
   the answer.
2. **Fits:** one request.
3. **Does not fit:** map-reduce. Each chunk is condensed to notes (*map*), then
   the notes are summarised into the final answer (*reduce*). Chunks split on
   paragraph boundaries, falling back to sentence ends (and to a hard cut if
   there is neither), with 400 characters of overlap.
4. If the notes themselves overflow, they are condensed once more rather than
   truncated.

Retryable errors are retried (four attempts) with backoff, answers are streamed,
and finished summaries are cached on disk (up to 300), so repeating one makes no
request.

> **Ollama note.** Ollama's default context can be much smaller than what a model
> supports, so the app sends `options.num_ctx` explicitly.

### Providers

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

Groq, OpenRouter, Together and Hugging Face share one OpenAI-compatible
implementation; only base URL and key differ. Temperature is 0.3 throughout —
summarising should be faithful, not creative. Keys are entered in Settings; the
app does not read them from environment variables. Ollama models can be
downloaded and deleted from Settings.

---

## External dependencies

### Dart packages

`pdfrx` · `flutter_tts` · `flutter_markdown_plus` · `archive` · `html` · `xml` ·
`http` · `shared_preferences` · `flutter_secure_storage` · `file_picker` ·
`path_provider` · `path` · `crypto` · `tray_manager` · `dbus` ·
`cupertino_icons`

No state-management library, no ORM, no LLM framework.

### External programs

| Program | Purpose | Without it |
|---|---|---|
| `piper` + a voice | Neural TTS, export | espeak-ng or system voice; no export |
| `pw-play` / `paplay` / `aplay` / `afplay` / `ffplay` / PowerShell | Plays Piper's WAV files | Piper unavailable |
| `spd-say` | Linux fallback TTS | No read-aloud on Linux unless Piper works |
| `tesseract` | OCR | Scanned pages cannot be read |
| `ffmpeg` | Audiobook export | No export |
| `ollama` | Local LLM | Cloud providers only |
| `mpv` / `ffplay` and others | Background audio from a folder | No folder playback |
| `playerctl` / `busctl` | Control other players (Linux) | Not offered |
| `systemd-inhibit` / `caffeinate` | Keep awake in Car Mode | Screen may dim |

---

## Building

```bash
flutter build linux --release     # → build/linux/x64/release/bundle
flutter build macos --release     # on macOS
flutter build windows --release   # on Windows
```

### Linux prerequisites

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  libsecret-1-dev libjsoncpp-dev libayatana-appindicator3-dev lld
```

**Toolchain note.** If the build fails with
`Failed to find any of [ld.lld, ld] in /usr/lib/llvm-18/bin`, that directory has
clang but no linker. Either install it:

```bash
sudo apt install lld-18
```

or use a shim on `PATH` (no root required):

```bash
mkdir -p ~/.local/llvm-shim/bin && cd ~/.local/llvm-shim/bin
cp /usr/lib/llvm-18/bin/clang clang      # a real file, not a symlink:
ln -sf clang clang++                     # the resolver canonicalises symlinks
ln -sf /usr/bin/ld ld
ln -sf /usr/bin/ld ld.lld
PATH="$HOME/.local/llvm-shim/bin:$PATH" flutter build linux --release
```

---

## Testing

```bash
flutter test --concurrency=1
```

**332 tests in 36 files** (two wakelock tests run only on
macOS and one export test needs ffmpeg and ffprobe). Use `--concurrency=1`: the CI
configuration notes that the parallel runner deadlocks on this suite.

| Suites (`_test.dart`) | Covers |
|---|---|
| `architecture` | The layering rules in `docs/DESIGN.md` |
| `classifier` | Type detection **and its bias** towards storybook |
| `provider`, `summariser` | Registry, keys required before a request, context budgets, chunking, map-reduce, retry, cancellation, streaming |
| `text_document`, `markdown` | EPUB spine order, text decoding, Markdown-to-speech conversion |
| `library_scan`, `library_tree`, `library_watcher` | What counts as a book, ordering, folder tree, search, change watching |
| `bookmark`, `settings_bookmark`, `settings_voice`, `annotation` | Persistence, corrupt storage, Markdown export |
| `tts`, `ocr`, `platform_hints`, `runtime_env`, `pronunciations` | Engine and tool discovery, install hints, pronunciation rules |
| `audiobook_exporter` | Chapter planning, WAV durations, the ffmpeg arguments |
| `reader_chrome`, `reading_anchor`, `relative_folder` | Night mode and Car Mode overlays, sleep positions, folder labels |
| `playback_remote`, `reader_shortcuts`, `wakeful` | Tray and MPRIS controls, keyboard, keep-awake |
| `recommender`, `stats`, `concurrency`, `dictionary` | Suggestions, streaks, bounded concurrency, word normalisation |

The EPUB suite builds its own EPUB in memory, and provider tests assert that
requests *don't* happen without a key.

---

## Configuration and storage

| Data | Location |
|---|---|
| Settings, positions, bookmarks, highlights, favourites, stats, pronunciations, token usage | `SharedPreferences` |
| API keys | Platform secure store |
| Covers, OCR text, summaries | `getApplicationCacheDirectory()` → `covers/`, `ocr/`, `summaries/` |
| Piper voices | `piper-voices/` in the user data directory (Linux `~/.local/share`, macOS `~/Library/Application Support`, Windows `%LOCALAPPDATA%`) |
| Your books | **Wherever they already are. Never modified.** |

---

## Known limitations

See the list in the [root README](../README.md#known-limitations). In addition:

- **No mobile targets**: there is no `android/` or `ios/` directory.
- **Audiobook export needs Piper**, so it is unavailable on macOS without a
  working Piper build.
- **OCR uses Tesseract's default language** (normally English).
- **Token usage is recorded but not shown** anywhere in the app.
- **A dictionary service exists in the code** but no screen uses it.

---

## Licence

MIT licensed (see LICENSE). No book content is included in this repository, and
`.gitignore` blocks the common book formats and WAV, MP3 and OGG audio.
