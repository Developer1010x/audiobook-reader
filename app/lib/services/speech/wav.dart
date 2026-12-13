import 'dart:typed_data';

/// The part of PCM WAV [bytes] after [from], as a playable WAV of its own.
///
/// How pause resumes mid-sentence: the player is ended outright, because a
/// frozen one goes on sounding until the OS has drained its buffer (about three
/// seconds on macOS), and the rest of the clip is played when asked for.
///
/// Null when there is nothing left to play, or [bytes] is not a PCM WAV.
Uint8List? wavAfter(Uint8List bytes, Duration from) {
  if (bytes.length < 44) return null;
  final view = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;

  int? byteRate;
  int? frame;
  // Walked, not assumed to be 44 bytes in: writers may put chunks before data.
  var at = 12;
  while (at + 8 <= bytes.length) {
    final size = view.getUint32(at + 4, Endian.little);
    if (tag(at) == 'fmt ' && at + 24 <= bytes.length) {
      byteRate = view.getUint32(at + 16, Endian.little);
      frame = view.getUint16(at + 20, Endian.little);
    } else if (tag(at) == 'data') {
      if (byteRate == null || frame == null || frame == 0) return null;
      final start = at + 8;
      final end = (start + size).clamp(start, bytes.length);
      var skip = from.inMicroseconds * byteRate ~/ 1000000;
      skip -= skip % frame; // landing mid-sample turns the rest into noise
      if (skip < 0) skip = 0;
      if (start + skip >= end) return null;
      final left = end - start - skip;
      final out = Uint8List(start + left)
        ..setRange(0, start, bytes)
        ..setRange(start, start + left, bytes, start + skip);
      ByteData.sublistView(out)
        ..setUint32(4, out.length - 8, Endian.little)
        ..setUint32(at + 4, left, Endian.little);
      return out;
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

/// Duration of a PCM WAV, read from its header. Null if it is not one.
///
/// Walks the RIFF chunks rather than assuming a 44-byte header: writers
/// are free to put a LIST chunk before `data`.
Duration? wavDuration(Uint8List bytes) {
  if (bytes.length < 12) return null;
  final data = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  int? byteRate;
  var at = 12;
  while (at + 8 <= bytes.length) {
    final id = tag(at);
    final size = data.getUint32(at + 4, Endian.little);
    if (id == 'fmt ' && at + 20 <= bytes.length) {
      byteRate = data.getUint32(at + 16, Endian.little);
    } else if (id == 'data') {
      if (byteRate == null || byteRate == 0) return null;
      // A streaming writer may leave the size as 0 or 0xFFFFFFFF; trust the
      // bytes actually present instead.
      final available = bytes.length - (at + 8);
      final length = (size == 0 || size > available) ? available : size;
      return Duration(microseconds: length * 1000000 ~/ byteRate);
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}
