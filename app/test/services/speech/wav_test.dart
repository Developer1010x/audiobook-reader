import 'dart:typed_data';

import 'package:audiobook_reader/services/speech/audiobook_exporter.dart';
import 'package:audiobook_reader/services/speech/wav.dart';
import 'package:flutter_test/flutter_test.dart';

/// [seconds] of 16-bit mono at 1 kHz, each sample holding its own index.
Uint8List wav(int seconds) {
  final samples = seconds * 1000;
  final out = Uint8List(44 + samples * 2);
  final d = ByteData.sublistView(out);
  void tag(int at, String s) => out.setAll(at, s.codeUnits);
  tag(0, 'RIFF');
  d.setUint32(4, out.length - 8, Endian.little);
  tag(8, 'WAVEfmt ');
  d
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 1000, Endian.little)
    ..setUint32(28, 2000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  d.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    d.setUint16(44 + i * 2, i, Endian.little);
  }
  return out;
}

void main() {
  test('keeps exactly the part after the cut', () {
    final rest = wavAfter(wav(3), const Duration(milliseconds: 1500))!;
    expect(AudiobookExporter.wavDuration(rest),
        const Duration(milliseconds: 1500));
    expect(ByteData.sublistView(rest).getUint16(44, Endian.little), 1500);
  });

  test('a cut before the start keeps all of it', () {
    final rest = wavAfter(wav(1), const Duration(milliseconds: -200))!;
    expect(AudiobookExporter.wavDuration(rest), const Duration(seconds: 1));
  });

  test('never lands half-way through a sample, which would be noise', () {
    final rest = wavAfter(wav(1), const Duration(microseconds: 500700))!;
    expect((rest.length - 44).isEven, isTrue);
    expect(ByteData.sublistView(rest).getUint16(44, Endian.little), 500);
  });

  test('nothing left, or not a WAV, is null rather than a broken file', () {
    expect(wavAfter(wav(1), const Duration(seconds: 2)), isNull);
    expect(wavAfter(Uint8List(100), Duration.zero), isNull);
  });
}
