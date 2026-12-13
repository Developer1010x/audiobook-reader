# Audier

[![CI](https://github.com/Developer1010x/audiobook-reader/actions/workflows/ci.yml/badge.svg)](https://github.com/Developer1010x/audiobook-reader/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/Developer1010x/audiobook-reader)](https://github.com/Developer1010x/audiobook-reader/releases/latest) [![License: MIT](https://img.shields.io/badge/License-MIT-2EA44F)](LICENSE) ![Platforms: Linux | macOS | Windows](https://img.shields.io/badge/Flutter-Linux_%7C_macOS_%7C_Windows-02569B?logo=flutter&logoColor=white)

**A private, local-first reader and audiobook player for the books you already own.**

Open any PDF, EPUB, Word or OpenDocument file, PowerPoint deck, Markdown or text file. Read it on screen, have it read aloud (in a
natural voice), OCR scanned PDF pages, and — when you ask — get study aids from a local or cloud model.

Your books are read where they sit. Nothing is copied, uploaded or modified, and nothing
reaches a third party unless you name a cloud provider yourself.

<p>
  <a href="https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier-macos.dmg"><img src="docs/download/macos.svg" alt="Download for macOS" height="56"></a>
  <a href="https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier-windows-x64.zip"><img src="docs/download/windows.svg" alt="Download for Windows" height="56"></a>
  <a href="https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier-x86_64.AppImage"><img src="docs/download/linux.svg" alt="Download for Linux" height="56"></a>
</p>

Each button downloads the newest version. Also: the [Debian/Ubuntu package](https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier_amd64.deb),
[all files and checksums](https://github.com/Developer1010x/audiobook-reader/releases/latest) ·
[Get started](#get-started) · [Screenshots](#screenshots)

![Audier reading Frankenstein aloud, highlighting each sentence as it is spoken, then pausing](docs/screenshots/read-aloud.gif)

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
| **Reads books, documents and slides** | PDF with real page rendering; EPUB parsed from the OPF spine; Word (`.docx`) and OpenDocument text (`.odt`) with headings, lists and tables; PowerPoint (`.pptx`) and OpenDocument (`.odp`) decks shown a slide at a time, title first, with the speaker notes a click away; Markdown rendered (headings, lists, code, tables and Mermaid flowcharts); and plain text. All but PDF get synthetic pages, so page numbers, resume and page ranges work as they do for PDF |
| **Reads aloud** | A natural voice (Kokoro) that runs on your computer, downloaded once from Settings, with narrators for English, Spanish, French, Italian, Portuguese, Hindi, Japanese and Chinese. Each book's language is detected on the device and given a narrator who speaks it (change either from the Voice menu). Sentences are prepared a little ahead, so playback starts in about a second. Without it: Piper if installed, otherwise the system voice |
| **Follows along** | Highlights the sentence being read, and the word being spoken inside it (in books, documents, slides and PDFs; can be turned off in Settings), and scrolls with it. Tap a sentence to start reading from it |
| **Pauses properly** | Resumes from the same word. Pause for a set time, after this sentence or at the end of the page, and rewind a little after a long break |
| **Handles scanned books** | PDF pages with no embedded text are OCRed with Tesseract and the result is cached |
| **Controls playback** | Tray menu on desktop, media keys on Linux (MPRIS), a sleep timer (duration, end of page or end of chapter, with a fade) and a Car Mode with six large controls |
| **Studies with you** | Summaries, flashcards, key terms and more, and questions about the whole book answered with page numbers. **Explain** takes a slide or page apart for a learner, with an example and a diagram; **Teach** turns it into a lesson outline, a question for the class and the misconceptions to expect. Decks open on Explain, with an "Explain this slide" button. Runs on your computer with Ollama, or with your own Claude, OpenAI or Gemini key |
| **Draws diagrams** | Mermaid flowcharts in Markdown books and AI answers are drawn by the app itself, offline, in light and dark; anything it cannot draw is shown as source |
| **Remembers** | Bookmarks and saved highlights with notes, painted on the page in EPUB, Word, OpenDocument, slide, Markdown and text books (copy them out as Markdown), resume position per book, reading streaks and a 14-day sparkline |
| **Organises** | Folder tree, search, favourites, "Continue reading" and suggested books; the library rescans when files change |
| **Exports audiobooks** | A book to one `.m4b` with chapter markers, rendered by the natural voice and encoded by ffmpeg |
| **Fixes pronunciation** | A list of names and terms the voice gets wrong, applied to book read-aloud and export |
| **Keeps itself up to date** | Offers new versions on macOS, Windows and Linux, checks each download against its published checksum, and restarts into the new one |
| **Keyboard on desktop** | Space play/pause, Shift+Space pause after the sentence, ←/→ sentence, ↑/↓ speed, PgUp/PgDn page, ⌘/Ctrl+B bookmark, ⌘/Ctrl+F search (PDF), Esc back |
| **Plays your own audio** | Background audio from a folder, or control of other media players (Linux) |

The **AI assist** button is on every book and does nothing until you use it. A local text
classifier guesses what each book is, which only affects what is recommended.

---

## Screenshots

These use public-domain books from [Project Gutenberg](https://www.gutenberg.org).

### A tour of every feature

![A tour of Audier: the launch, the library, asking a PDF a question, a novel read aloud word by word, pause options, reading-view settings, voices by language, Car Mode, a slide deck read aloud, notes with a diagram, study cards and settings](docs/screenshots/tour.gif)

In order: the launch and library · a PDF with **AI assist**, a question answered with its page
and how it was found · **read aloud** with the sentence and the spoken word lit · **pause
options** · text size, width and line spacing · **voices** grouped by language · **Car Mode** ·
a **slide deck** read word by word · **notes with a diagram** · **study** cards · **settings**.
The wait while the local model answered is cut out. [Watch it as a video (MP4)](docs/screenshots/tour.mp4).

| | |
|---|---|
| ![The library, with Continue reading, suggestions and folders](docs/screenshots/library.png) | ![A PDF page in the reader](docs/screenshots/reader.png) |
| **Library:** your folder as shelves, with Continue reading, suggestions and a reading streak | **Reader:** PDFs rendered as pages; EPUB, Markdown and text as flowing text |
| ![The AI assist panel beside the page, with suggested questions](docs/screenshots/ai-assist.png) | ![A question answered with a page citation](docs/screenshots/ask-the-book.png) |
| **AI assist:** docked beside the page, with suggested questions | **Ask this book:** answers cite their pages and explain how they were found |
| ![A sentence highlighted as it is read aloud](docs/screenshots/read-aloud.png) | ![The paused bar over the page](docs/screenshots/paused.png) |
| **Read aloud:** the sentence being spoken is highlighted | **Paused:** how long, which page, and Resume |
| ![Pause options](docs/screenshots/pause-options.png) | ![Choosing an AI provider in Settings](docs/screenshots/settings-ai.png) |
| **Pause options:** pause for a while, later, or rewind after a break | **AI settings:** Auto uses AI on your computer first |
| ![Lesson notes with a diagram drawn in the app](docs/screenshots/notes-diagram.png) | ![A slide being read aloud, word by word, with speaker notes](docs/screenshots/slides.png) |
| **Notes with diagrams:** Markdown is rendered, and Mermaid diagrams are drawn in the app, offline | **Slides:** PowerPoint decks shown a slide at a time with speaker notes; each word lights up as it is spoken |
| ![A study card with its answer and four grades](docs/screenshots/study.png) | |
| **Study:** flashcards and highlights come back just before you would forget them | |

---

## The privacy boundary

**Always local** — library scanning, PDF rendering, EPUB, Word, PowerPoint and OpenDocument parsing, text extraction, OCR,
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

**Updates** — once a day Audier asks GitHub which version is newest. Nothing about you or
your books is sent, and it can be turned off in Settings → Updates. An update is only
installed when you choose it, after the download matches the checksum published with the
release.

API keys are entered in Settings and kept in the platform's secure store (through
`flutter_secure_storage`), never in preferences and never in a file in this repository.
`.gitignore` blocks the common book, document and slide formats and WAV, MP3 and OGG audio, so an accidental
`git add .` is unlikely to leak a library. It does not block `.md` books or `.m4b` exports.

---

## Get started

### 1. Install

[Download the latest release](https://github.com/Developer1010x/audiobook-reader/releases/latest):

| Platform | File | First launch |
|---|---|---|
| **macOS** 12+ (Apple silicon and Intel) | [`Audier-macos.dmg`](https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier-macos.dmg) | Drag Audier to Applications and open it. macOS blocks it once because it is not notarized: go to **System Settings → Privacy & Security → Open Anyway** |
| **Windows** 10/11 | [`Audier-windows-x64.zip`](https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier-windows-x64.zip) | Extract the whole zip and run **Install Audier.bat** (choose **More info → Run anyway** if Windows asks). It installs for you alone and adds Start-menu and desktop shortcuts |
| **Linux**, any distribution | [`Audier-x86_64.AppImage`](https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier-x86_64.AppImage) | `chmod +x Audier-x86_64.AppImage`, then run it |
| **Debian / Ubuntu** | [`Audier_amd64.deb`](https://github.com/Developer1010x/audiobook-reader/releases/latest/download/Audier_amd64.deb) | `sudo apt install ./Audier_amd64.deb` |

Nothing else is needed: no Python, no packages, no account. From 2.0.1 on, Audier offers
new versions itself.

### 2. Choose your books

On first launch, pick the folder where your books are. Audier reads `.pdf`, `.epub`, `.docx`, `.odt`,
`.pptx`, `.odp`, `.md` and `.txt` files in it and all its subfolders, and never changes, moves or uploads them.

No books to hand? This downloads four public-domain ones into a sample folder:

```bash
mkdir -p ~/Books && cd ~/Books
curl -LO https://www.gutenberg.org/cache/epub/84/pg84-images-3.epub      # Frankenstein
curl -LO https://www.gutenberg.org/cache/epub/1342/pg1342-images-3.epub  # Pride and Prejudice
curl -LO https://www.gutenberg.org/cache/epub/11/pg11.txt                # Alice in Wonderland
curl -LO https://www.gutenberg.org/files/33283/33283-pdf.pdf             # Calculus Made Easy
```

### 3. Get the natural voice

Open **Settings → Read-aloud → Get the natural voice**. It is a single 330 MB download;
after that it works offline. Then open a book and press **Space** or ▶ to listen.

### 4. Set up AI (optional)

AI assist works with any of these. Leave the setting on **Auto** and it picks the AI on
your computer first.

- **Free and private:** install [Ollama](https://ollama.com), then:
  ```bash
  ollama pull qwen2.5:7b          # answers (or llama3.2:3b on a smaller machine)
  ollama pull nomic-embed-text    # lets "Ask this book" search by meaning
  ```
- **Cloud:** add a Claude, OpenAI or Gemini key in **Settings → AI provider**. Only the
  passages needed for an answer are sent, and Auto asks before using a cloud AI the
  first time.
- **Your own server:** LM Studio, llama.cpp or anything OpenAI-compatible, under
  **My own AI server**.

### Other optional tools

| Tool | For | Install |
|---|---|---|
| Tesseract | Reading scanned PDF pages | `brew install tesseract` · `sudo apt install tesseract-ocr` · `winget install UB-Mannheim.TesseractOCR` |
| ffmpeg | Exporting a book as an `.m4b` audiobook | `brew install ffmpeg` · `sudo apt install ffmpeg` · `winget install ffmpeg` |

The app tells you when a feature needs one of these.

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
- **Mermaid: flowcharts only.** Sequence, class, Gantt and other diagram types are shown as
  source. Images in Markdown are never loaded; their alt text is shown instead.
- **Word highlighting is estimated** for the natural voices, from how far into the sentence's audio
  playback has got: right to within a word most of the time. The macOS voice reports its words
  exactly. With the Windows or Linux system voice there is no follow-along highlighting at all.
- **Saved highlights are not painted on PDF pages**; they are painted in EPUB, Word,
  OpenDocument, slide, Markdown and text books, and listed for all.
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
