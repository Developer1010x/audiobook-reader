import 'package:audiobook_reader/ui/brand.dart';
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
