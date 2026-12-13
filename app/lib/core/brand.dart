
import 'package:flutter/material.dart';

/// Audier's colours and type, taken from the icon.
///
/// Two colours with two jobs: indigo is the book (structure, pages, chrome) and
/// amber is the voice. Anything you can hear is amber, and nothing else is, so
/// a glance says what is being read aloud.
class Brand {
  const Brand._();

  static const indigo = Color(0xFF4C3FD6);
  static const night = Color(0xFF191B57);
  static const voice = Color(0xFFFFB547);
  static const voiceDeep = Color(0xFFFF8A3D);

  /// Amber dark enough to draw with on the light ground (3:1 and more), for
  /// listening progress on paper, where [voiceDeep] all but disappears.
  static const voiceOnPaper = Color(0xFF9A4D00);

  /// What sits on amber: dark, because amber is a light colour.
  static const onVoice = Color(0xFF2A1600);

  /// The light ground: a cool, faintly violet paper.
  static const paper = Color(0xFFF7F5FF);

  /// The dark ground: night ink rather than black, so a white page beside it
  /// does not glare.
  static const ink = Color(0xFF14152F);

  static const voiceGradient = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [voiceDeep, voice],
  );

  /// Literata, a serif designed for reading on screens, at [weight]. Book
  /// titles and book text use it; the controls around them do not.
  static TextStyle literata({double? size, int weight = 400, Color? color, double? height}) =>
      TextStyle(
        fontFamily: 'Literata',
        fontSize: size,
        fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
        // A variable font: the weight has to be asked of the font itself.
        fontVariations: [FontVariation('wght', weight.toDouble())],
        color: color,
        height: height,
      );
}
