# Requirements

These requirements were written from the code as it stands, so they describe what the
application does rather than an earlier specification.

## Purpose

Audier lets you read, listen to and study books you already own, from a folder on your own
disk. Book text stays on the machine unless you choose a cloud AI provider.

## Users

Inferred from the features, not from user research:

- people with a personal library of PDF, EPUB, Markdown and text files;
- listeners who want books read aloud, including at bedtime or while driving;
- students who want summaries, flashcards or interview questions from textbooks.

It is a single-user desktop application with no accounts.

## Functional requirements

Paths are relative to `app/lib/`.

| ID | The application must | Where in the code |
|---|---|---|
| F1 | Scan a chosen folder for `.pdf`, `.epub`, `.txt` and `.md` files, show them as a folder tree and rescan on change | `services/library/library_service.dart`, `models/library_node.dart`, `services/library/library_watcher.dart` |
| F2 | Search, sort and mark favourites; show "Continue reading" and suggested books | `ui/library/library_screen.dart`, `services/library/recommender.dart` |
| F3 | Render PDFs with outline, search, zoom, page jump and night mode | `ui/reader/pdf_reader_screen.dart` |
| F4 | Show EPUB, Markdown and text as paginated flowed text | `services/document/text_document.dart`, `ui/reader/text_reader_screen.dart` |
| F5 | Read aloud with Piper, speech-dispatcher or the system voice, advancing page by page | `services/speech/tts_service.dart`, `services/speech/piper_tts.dart` |
| F6 | Highlight the spoken sentence (Piper) and start from a tapped sentence | `services/document/spoken_text.dart`, the two reader screens |
| F7 | OCR scanned PDF pages and cache the text | `services/document/ocr_service.dart`, `services/document/reader_service.dart` |
| F8 | Stop after a duration, page or chapter, and offer to resume | `services/playback/sleep_timer.dart`, `services/document/chapter_index.dart`, `ui/reader/reader_playback.dart` |
| F9 | Offer a Car Mode with large controls | `ui/car_mode/car_mode_screen.dart` |
| F10 | Allow control from the tray, and from media keys on Linux | `services/playback/desktop_tray.dart`, `services/playback/mpris_server.dart`, `services/playback/playback_remote.dart` |
| F11 | Keep bookmarks and highlights with notes; copy highlights as Markdown | `models/`, `services/preferences/settings_service.dart`, `ui/reader/notes_sheet.dart`, `ui/reader/bookmarks_sheet.dart` |
| F12 | Record pages read and show a streak and 14-day sparkline | `services/preferences/stats_service.dart`, `ui/library/reading_stats.dart` |
| F13 | Classify each book and let the user override the type | `services/library/classifier.dart`, `ui/reader/pdf_reader_screen.dart` |
| F14 | For any book, produce five kinds of study aid at four lengths from nine providers; answer questions about the book and show how | `services/llm/`, `ui/assist/summary_sheet.dart` |
| F15 | Download and delete Ollama models | `services/llm/ollama_manager.dart`, `ui/settings/model_manager_sheet.dart` |
| F16 | Export a book as `.m4b` with chapter markers | `services/speech/audiobook_exporter.dart`, `ui/reader/export_sheet.dart` |
| F17 | Apply the user's pronunciation fixes to read-aloud and export | `services/speech/pronunciations.dart` |
| F19 | Pause in place, for a while, or at the end of a sentence or page, and resume from there | `services/playback/pause_controller.dart`, `ui/reader/pause_widgets.dart` |
| F18 | Play audio from a folder, or control other media players on Linux | `services/playback/media_player_service.dart`, `ui/reader/music_sheet.dart` |

## Non-functional requirements

"Review" means that no automated test was found that checks the requirement as a whole.

| ID | Requirement | How it is checked |
|---|---|---|
| N1 | Book text goes to a cloud provider only after an explicit choice and with a stored key | `app/test/provider_test.dart` (keys required, unknown provider falls back to Ollama); review |
| N2 | The library is never modified | Review |
| N3 | API keys are kept in the platform secure store | Review of `services/preferences/settings_service.dart` |
| N4 | Long texts are chunked, not silently truncated | `app/test/summariser_test.dart` |
| N5 | Uncertain classification must not unlock AI | `app/test/classifier_test.dart` |
| N6 | Builds on Linux, macOS and Windows | CI builds and tests all three (`.github/workflows/ci.yml`) |
| N7 | A missing optional tool is reported, not a crash | `ocr_test`, `tts_test`, `platform_hints_test`; review for the rest |
| N8 | Corrupt stored data does not crash the app | `bookmark_test`, `annotation_test` |
| N9 | The interface stays responsive (parsing off the UI isolate, bounded concurrency) | `concurrency_test`; there are no performance benchmarks |

## Environment

- Desktop: Linux, macOS 12 or later, or Windows.
- Build: Flutter 3.41.6 (Dart SDK 3.11.4 or later in the 3.x series). Platform build
  packages are listed in the [README](../README.md#build-a-desktop-binary).
- Optional programs: Piper with a voice, speech-dispatcher, Tesseract, ffmpeg, Ollama.
  See the [technical reference](../app/README.md#external-programs).
- Network: needed only for cloud providers and for downloading Ollama models.
- The superseded Python prototype in `prototype/` needs Python 3.11 or later.

## Out of scope

Not provided by the current code:

- Android, iOS and web builds;
- user accounts, cloud sync or a bundled catalogue of books;
- editing books, or formats other than PDF, EPUB, Markdown and text in the Flutter app;
- rendering Markdown books as formatted documents;
- painting saved highlights on the page;
- a dictionary lookup screen (a service exists but is not connected);
