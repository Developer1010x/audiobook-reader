import 'dart:async';

import 'package:audiobook_reader/models/annotation.dart';
import 'package:audiobook_reader/models/bookmark.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/ui/reader/bookmarks_sheet.dart';
import 'package:audiobook_reader/ui/reader/music_sheet.dart';
import 'package:audiobook_reader/ui/reader/notes_sheet.dart';
import 'package:audiobook_reader/ui/reader/pause_widgets.dart';
import 'package:audiobook_reader/ui/reader/reader_dialogs.dart';
import 'package:audiobook_reader/ui/reader/reader_playback.dart';
import 'package:audiobook_reader/ui/study/study_screen.dart';
import 'package:flutter/material.dart';

/// Bookmarks, highlights, the sheets and the menu entries both readers offer.
///
/// [ReaderPlayback] is the voice; this is everything else the two screens would
/// otherwise each keep a copy of.
mixin ReaderActions<T extends StatefulWidget> on ReaderPlayback<T> {
  // ── supplied by the host ──

  void goToPage(int page);

  /// The page on screen. The PDF viewer knows it sooner than [page] does.
  int get visiblePage => page;

  Future<String> textOfPage(int page);

  Future<void> export();

  // ── bookmarks and highlights ──

  @override
  Future<bool> bookmarkHere() async {
    if (pageCount == 0) return false;
    final target = visiblePage;
    // Adds only, never removes: a mis-aimed second press in a car must not
    // throw away the bookmark the first one made.
    if (settings.isBookmarked(book.id, target)) return false;
    await _addBookmark(target);
    if (mounted) setState(() {});
    return true;
  }

  Future<void> toggleBookmark() async {
    if (pageCount == 0) return;
    final target = visiblePage;
    if (settings.isBookmarked(book.id, target)) {
      await settings.removeBookmark(book.id, target);
    } else {
      await _addBookmark(target);
    }
    if (mounted) setState(() {});
  }

  Future<void> _addBookmark(int target) async {
    // The page's opening words, so the bookmark list is readable. A page whose
    // text cannot be read is still worth bookmarking.
    var preview = '';
    try {
      preview = (await textOfPage(target)).replaceAll('\n', ' ').trim();
    } catch (_) {}
    await settings.addBookmark(
      book.id,
      Bookmark(
        page: target,
        preview: preview,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Offer [quote] for highlighting, optionally with a note.
  Future<void> annotate(String quote) async {
    final text = quote.trim();
    if (text.isEmpty) return;
    final target = visiblePage;
    // The book should not run on while its reader is busy writing.
    final wasPlaying = settings.pauseForNotes && tts.isSpeaking;
    if (wasPlaying) await pausePlayback();
    if (!mounted) return;
    final edit = await showAnnotationEditor(context: context, quote: text);
    if (wasPlaying && mounted) unawaited(resumePlayback());
    if (edit == null) return;
    await settings.addAnnotation(
      book.id,
      Annotation(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        page: target,
        quote: text,
        note: edit.note,
        color: edit.color,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (mounted) setState(() {});
  }

  // ── sheets ──

  /// Background audio — the fallback when speech is unavailable or unwanted.
  void openMusic() =>
      _openSheet((_) => MusicSheet(settings: settings, player: music));

  void openNotes() => _openSheet((_) =>
      NotesSheet(book: book, settings: settings, onGoToPage: goToPage));

  void openBookmarks() => _openSheet((_) =>
      BookmarksSheet(book: book, settings: settings, onGoToPage: goToPage));

  void _openSheet(WidgetBuilder builder) {
    unawaited(showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: builder,
      // Notes and bookmarks may have been deleted while it was open.
    ).then((_) => mounted ? setState(() {}) : null));
  }

  void openPauseOptions() => _openSheet((_) => PauseSheet(
        pause: pause,
        settings: settings,
        isSpeaking: tts.isSpeaking,
        tracksSentences: tts.tracksSegments,
        onPauseFor: (length) => unawaited(pausePlayback(resumeAfter: length)),
        onPauseAt: schedulePause,
        onRestartPage: () => unawaited(restartPage()),
      ));

  /// What floats over the page while paused, or null.
  Widget? pausedBar() => !pause.isPaused
      ? null
      : PausedBar(
          pause: pause,
          page: page,
          onResume: () => unawaited(resumePlayback()),
          onBack: () => unawaited(skipSentences(-1)),
          onForward: () => unawaited(skipSentences(1)),
          onBookmark: () => unawaited(bookmarkHere()),
          onOptions: openPauseOptions,
        );

  void snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // ── menu ──

  /// The reader's overflow menu. Each entry's value *is* its action.
  Widget readerMenu(List<PopupMenuEntry<VoidCallback>> Function() entries) =>
      PopupMenuButton<VoidCallback>(
        icon: const Icon(Icons.more_vert),
        tooltip: 'More options',
        onSelected: (action) => action(),
        itemBuilder: (_) => entries(),
      );

  PopupMenuItem<VoidCallback> menuItem(
    IconData icon,
    String title,
    VoidCallback action, {
    String? subtitle,
    String? trailing,
  }) =>
      PopupMenuItem(
        value: action,
        child: ListTile(
          dense: true,
          leading: Icon(icon),
          title: Text(title),
          subtitle: subtitle == null
              ? null
              : Text(subtitle, style: const TextStyle(fontSize: 11)),
          trailing: trailing == null ? null : Text(trailing),
        ),
      );

  PopupMenuItem<VoidCallback> menuToggle(
          String title, bool checked, VoidCallback flip) =>
      CheckedPopupMenuItem(
        value: () => setState(flip),
        checked: checked,
        child: Text(title),
      );

  List<PopupMenuEntry<VoidCallback>> listeningEntries() => [
        menuItem(Icons.directions_car_outlined, 'Car Mode', enterCarMode,
            subtitle: 'Six large controls, nothing to read'),
        menuItem(Icons.bedtime_outlined, 'Sleep timer', openSleepSheet,
            subtitle: chapters.hasChapters
                ? 'Duration, end of page, or end of chapter'
                : 'Duration, or end of page'),
        const PopupMenuDivider(),
        menuItem(Icons.library_music_outlined, 'Background audio', openMusic),
      ];

  List<PopupMenuEntry<VoidCallback>> notesEntries() => [
        menuItem(Icons.edit_note, 'Highlights and notes', openNotes,
            trailing: '${settings.annotationCount(book.id)}'),
        menuItem(Icons.bookmarks_outlined, 'All bookmarks', openBookmarks),
        menuItem(Icons.style_outlined, 'Study this book', openStudy,
            subtitle: 'Cards from its flashcards and highlights'),
      ];

  void openStudy() => unawaited(Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => StudyScreen(bookId: book.id, bookTitle: book.title),
        ),
      ));

  PopupMenuEntry<VoidCallback> voiceEntry() => menuItem(
      Icons.record_voice_over_outlined, 'Voice', () => unawaited(pickVoice()),
      subtitle: TtsService.engineName);

  /// Choose this book's narrator, or correct the language it was detected as.
  Future<void> pickVoice() async {
    final voices = tts.availableVoices;
    if (voices.isEmpty) {
      snack('Get the natural voice in Settings → Read-aloud.');
      return;
    }
    final choice = await showVoiceDialog(context,
        voices: voices,
        current: NeuralSpeech.resolve(tts.voice),
        bookLanguage: settings.bookLanguage(book.id),
        askLanguage: true);
    if (choice == null || !mounted) return;
    switch (choice) {
      case VoicePicked(:final voice):
        setState(() => tts.voice = voice);
        await settings.setVoiceFor(book.id, voice,
            language: NeuralSpeech.languageOf(voice));
      case LanguagePicked(:final language):
        await settings.setLanguageOverride(book.id, language);
        // A narrator who speaks it, kept as this book's own choice so it
        // sticks; the current one stays if it already speaks the language.
        final narrator = NeuralSpeech.pick(
          language: language,
          available: voices,
          lastVoice: NeuralSpeech.resolve(tts.voice),
          languageVoice: settings.voiceForLanguage(language),
        );
        if (narrator != null) {
          setState(() => tts.voice = narrator);
          await settings.setVoiceFor(book.id, narrator,
              language: NeuralSpeech.languageOf(narrator));
        }
        // Back to the list, so the narrator it landed on can be heard and
        // changed in the same place.
        if (mounted) await pickVoice();
    }
  }

  PopupMenuEntry<VoidCallback> exportEntry() => menuItem(
      Icons.file_download_outlined,
      'Export audiobook (.m4b)',
      () => unawaited(export()));
}
