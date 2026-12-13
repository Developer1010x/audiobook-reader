import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';

/// How the word being spoken looks: solid amber, the voice's own colour, with
/// dark text on it so it reads in night mode too.
///
/// Only colours change between the word and the rest of its sentence, never
/// weight or size. A colour change is a repaint; anything that moved the text
/// would re-lay-out the whole page several times a second, and make the line
/// jiggle as the word walked along it. It is also why there is nothing to
/// animate, and so nothing for a reduced-motion setting to turn off.
TextStyle spokenWordStyle(TextStyle sentence) => sentence.copyWith(
  color: Brand.onVoice,
  backgroundColor: Brand.voice.withValues(alpha: 0.9),
);

/// The sentence being spoken, as one span per word and per gap between words.
///
/// Split this way whether or not a word is lit, so the span tree keeps the
/// same shape as the highlight moves word to word: Flutter then sees a style
/// change alone and repaints, instead of laying the page out again.
TextSpan spokenSentenceSpan(
  String text, {
  required TextStyle sentence,
  required TextStyle word,
  int? wordStart,
  GestureRecognizer? recognizer,
}) {
  final children = <TextSpan>[];
  var at = 0;
  for (final (start, end) in WordTiming.words(text)) {
    if (start > at) {
      children.add(
        TextSpan(text: text.substring(at, start), recognizer: recognizer),
      );
    }
    children.add(
      TextSpan(
        text: text.substring(start, end),
        // Never null, even unlit: a span gaining a style where it had none
        // counts as a layout change, however little the style differs.
        style: start == wordStart ? word : sentence,
        recognizer: recognizer,
      ),
    );
    at = end;
  }
  if (at < text.length) {
    children.add(TextSpan(text: text.substring(at), recognizer: recognizer));
  }
  return TextSpan(style: sentence, children: children);
}
