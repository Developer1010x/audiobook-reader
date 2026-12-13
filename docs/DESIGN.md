# Design

This describes the Flutter application in `app/`. The Python code in `prototype/` is a superseded
prototype and is not covered.

## Flow

```mermaid
flowchart TD
    folder["Library folder (read only)"] --> scan["library_service: file metadata"]
    scan --> shelves["Library screen"]
    shelves -->|PDF| pdf["PDF reader (pdfrx)"]
    shelves -->|EPUB, Markdown, text| text["Text reader (text_document)"]
    pdf -->|page without text| ocr["Tesseract, cached"]
    pdf --> strings["Page text and sentences"]
    ocr --> strings
    text --> strings
    strings --> tts["tts_service"]
    tts -->|Piper installed| piper["Piper, WAV, audio player"]
    tts -->|otherwise| system["spd-say or system voice"]
    strings --> export["audiobook_exporter: Piper and ffmpeg, .m4b"]
    strings -->|on request| cache{"Summary cached?"}
    cache -->|yes| answer["Answer"]
    cache -->|no| summariser["summariser: single pass or map-reduce"]
    summariser -->|default| ollama["Ollama on localhost"]
    summariser -->|chosen, with key| cloud["Cloud provider over HTTPS"]
    ollama --> answer
    cloud --> answer
```

## Layers

| Layer | May import | Holds |
|---|---|---|
| `ui/` | everything below | Screens and widgets, one folder per screen |
| `services/` | `models/`, `core/` | Behaviour, grouped as `library`, `document`, `speech`, `playback`, `preferences`, `llm`, `rag` and `updates`; no group may depend on another in a circle |
| `models/` | `core/` | Plain data and its codecs |
| `core/` | nothing | Concurrency, finding programs, RAM detection |

`app/test/architecture_test.dart` fails the build when any of this is broken.

## Module responsibilities

Paths are relative to `app/lib/`.

| Module | Responsibility |
|---|---|
| `main.dart` | Loads settings, stats and theme; starts the app, tray and MPRIS |
| `models/book.dart` | Path, title, extension, size and type. **Metadata only** |
| `models/library_node.dart` | Folder tree from a flat scan, dropping folders with no books |
| `models/bookmark.dart`, `models/annotation.dart` | Saved places and highlighted passages, with JSON codecs |
| `services/library/library_service.dart` | Recursive scan, extension filter, macOS `._` filter, separator-tolerant search |
| `services/library/library_watcher.dart` | Debounced rescan when files change |
| `services/document/reader_service.dart` | PDF text for a page or range, OCR fallback, classification sampling |
| `services/document/document_cache.dart` | Shares open PDF documents |
| `services/document/text_document.dart` | EPUB (zip, `container.xml`, OPF spine, XHTML) and text pagination |
| `services/document/spoken_text.dart` | Splits a PDF page into sentences mapped to on-page rectangles |
| `services/document/chapter_index.dart` | Chapter starts from a PDF outline or EPUB spine |
| `services/library/classifier.dart` | Guesses the book type from text signals, without a model |
| `services/speech/tts_service.dart`, `piper_tts.dart` (same folder) | Engine selection, pipelined playback; Piper and player discovery |
| `services/speech/neural_speech.dart`, `kokoro_tts.dart`, `voice_installer.dart` | One door to the neural voices; Kokoro in an isolate; its one-time download |
| `services/playback/pause_controller.dart` | How long a pause has lasted, when it ends, how far back to resume |
| `services/rag/` | Questions about a book: picking a method, keyword and meaning search, fusing and reranking them, and saying what was done |
| `services/updates/` | Finding a newer release on GitHub, checking the download against its checksum, and the per-platform scripts that swap it in |
| `services/llm/auto_select.dart` | Which AI answers when the setting is Auto, and why |
| `services/speech/pronunciations.dart` | Whole-word replacement before speaking |
| `services/document/ocr_service.dart` | Render, Tesseract, cache |
| `services/library/cover_service.dart` | First PDF page to a cached PNG |
| `services/speech/audiobook_exporter.dart` | Chapters to AAC, joined into `.m4b` |
| `services/playback/sleep_timer.dart`, `wakeful.dart` | Sleep endings and fade; keeping the machine awake |
| `services/playback/playback_remote.dart`, `desktop_tray.dart`, `mpris_server.dart` | One control point for the open reader, used by the tray and media keys |
| `services/playback/media_player_service.dart` | Folder audio playback; control of other MPRIS players |
| `services/library/recommender.dart` | "Suggested for you" ranking, with a reason for each |
| `services/preferences/settings_service.dart`, `stats_service.dart`, `theme_controller.dart` | Preferences and keys; pages per day; appearance |
| `core/concurrency.dart`, `runtime_env.dart`, `system_info.dart` | Bounded concurrency; finding programs and directories; RAM detection |
| `services/llm/` | Providers, prompt modes, lengths, summariser, cache, errors, usage ledger, Ollama models |
| `services/document/dictionary_service.dart` | Word lookup; not used by any screen |
| `ui/library/` | The library screen, book and folder tiles, reading stats |
| `ui/reader/` | The two readers and their sheets. What both share is in `reader_playback.dart` (voice, sleep, Car Mode), `reader_actions.dart` (bookmarks, highlights, menus) and `reader_chrome.dart` (widgets) |
| `ui/car_mode/` | The driving surface: screen, controls, and sizes and colours |
| `ui/assist/` | The AI study-aid sheet and its Markdown rendering |
| `ui/settings/` | Settings and the Ollama model manager |

## Main decisions and trade-offs

| Decision | Reason | Cost |
|---|---|---|
| Books are read in place; only metadata is held | Nothing to import, and the library cannot be damaged | Moving or renaming a file loses its saved position, since the path is its identity |
| Speech, OCR and the default model are separate local programs | Text stays on the machine; no large engines to bundle | Users install them, and the same approach does not carry over to phones |
| Piper preferred, with the platform voice as fallback | Better voice, fully offline | Highlighting, clean sleep stops and export work only with Piper |
| Sentence-sized segments rendered a little ahead | Playback starts early and the highlight can follow | Rate changes must restart the current sentence; no word-level highlighting |
| Own pagination for EPUB and text | Resume, page ranges and AI work the same across formats | Page numbers do not match a printed edition, and formatting is lost |
| A small EPUB parser instead of a library | Avoids a dependency that conflicts with the PDF engine | Only what the parser handles is shown |
| Rule-based classifier, biased towards storybook | No model call, so nothing is sent just to classify | Some books need their type set by hand, which affects recommendations only |
| Auto prefers AI on this computer; a cloud provider needs a saved key and is confirmed the first time | Privacy and cost stay under the user's control | One extra question |
| Searching by meaning uses Ollama only | Indexing reads the whole book, which must not go to a cloud provider | Without Ollama, search is by keyword |
| `sherpa_onnx` held below 2.0 | 2.x skips words it does not know, such as characters' names | Includes espeak-ng, which is GPL-3 |
| Map-reduce for long passages | Whole chapters are covered | More requests, and detail can be lost between steps |
| Platform tools for tray, media keys and keep-awake | Few dependencies | Behaviour differs by platform; media keys are Linux only |
| Flutter pinned to 3.41.6 | Newer releases did not compile the PDF engine dependency (see `ci.yml`) | Toolchain and `pdfrx` must be upgraded together |
