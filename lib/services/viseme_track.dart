import 'package:characters/characters.dart';

/// Papagayo-style mouth shapes, reduced to what the avatar morphs expose.
/// Vowels pick the matching A/E/I/O/U blend shape; [closed] is the
/// lip-press of m/b/p; [rest] is silence/punctuation.
enum MouthShape { a, e, i, o, u, closed, rest }

/// One segment of a timed viseme track: [shape] applies until playback
/// reaches the [end] fraction (0..1) of the utterance.
class VisemeSegment {
  final MouthShape shape;
  final double end;
  const VisemeSegment(this.shape, this.end);
}

/// Maps playback fraction → mouth shape. Linear scan is fine: utterances
/// have a handful of segments and this runs at 20 Hz.
extension VisemeLookup on List<VisemeSegment> {
  MouthShape shapeAt(double frac) {
    for (final s in this) {
      if (frac <= s.end) return s.shape;
    }
    return last.shape;
  }
}

/// Builds a Papagayo-style viseme timeline for [text]: each grapheme
/// cluster is classified by its vowel (script-aware for Latin, Indic,
/// Arabic and Cyrillic), weighted by roughly how long it takes to say,
/// then laid out over the utterance as cumulative fractions.
///
/// Consonants that don't close the lips inherit the previous vowel's
/// shape — a cheap stand-in for coarticulation that stops the mouth
/// flickering between every phoneme.
List<VisemeSegment> buildVisemeTrack(String text) {
  final items = <({MouthShape? s, double w})>[];
  for (final cluster in text.characters) {
    items.add(_classify(cluster));
  }
  // Resolve consonant "carry" segments to the last real vowel shape.
  var last = MouthShape.a;
  final resolved = <({MouthShape s, double w})>[];
  for (final it in items) {
    var s = it.s;
    if (s == null) {
      s = last;
    } else if (s != MouthShape.rest && s != MouthShape.closed) {
      last = s;
    }
    resolved.add((s: s, w: it.w));
  }
  final total = resolved.fold<double>(0, (a, it) => a + it.w);
  if (total <= 0) return const [];
  var acc = 0.0;
  return [
    for (final it in resolved) VisemeSegment(it.s, acc += it.w / total),
  ];
}

/// Classifies a grapheme cluster → (mouth shape, relative duration).
/// A null shape means "consonant: carry the previous vowel".
({MouthShape? s, double w}) _classify(String cluster) {
  MouthShape? shape;
  var letters = false;
  for (final r in cluster.runes) {
    final v = _vowelShape(r);
    if (v != null) {
      shape ??= v;
      letters = true;
    } else if (_isLetter(r)) {
      letters = true;
    } else if (r == 0x20) {
      // space inside a cluster — treat below
    }
  }
  if (shape != null) return (s: shape, w: 1.0);
  if (letters) {
    return _isClosed(cluster) ? (s: MouthShape.closed, w: 0.5) : (s: null, w: 0.45);
  }
  // Whitespace, punctuation, symbols — brief mouth rest. Punctuation
  // gets a slightly longer hold (comma/period pauses).
  final pause = cluster.runes.any((r) =>
      r == 0x2C || r == 0x2E || r == 0x3B || r == 0x3A || r == 0x21 ||
      r == 0x3F || r == 0x2026 || r == 0x964 || r == 0x965);
  return (s: MouthShape.rest, w: pause ? 0.9 : 0.35);
}

/// Vowel → mouth shape across the scripts our TTS voices cover.
/// Returns null for consonants, marks and unsupported scripts.
MouthShape? _vowelShape(int r) {
  // Latin (en, es, fr, de, pt, id)
  const latinA = 'aàáâäãåāăạảą';
  const latinE = 'eèéêëēĕėěẹẻẽ';
  const latinI = 'iìíîïĩīĭịỉyÿ';
  const latinO = 'oòóôöõōŏơọỏø';
  const latinU = 'uùúûüũūŭůụủw';
  final lower = String.fromCharCode(r).toLowerCase();
  if (latinA.contains(lower)) return MouthShape.a;
  if (latinE.contains(lower)) return MouthShape.e;
  if (latinI.contains(lower)) return MouthShape.i;
  if (latinO.contains(lower)) return MouthShape.o;
  if (latinU.contains(lower)) return MouthShape.u;

  // Cyrillic (ru)
  switch (r) {
    case 0x430: case 0x44F: case 0x410: case 0x42F: return MouthShape.a; // а я
    case 0x435: case 0x44D: case 0x415: case 0x42D: return MouthShape.e; // е э
    case 0x438: case 0x44B: case 0x418: case 0x42B: return MouthShape.i; // и ы
    case 0x43E: case 0x451: case 0x41E: case 0x401: return MouthShape.o; // о ё
    case 0x443: case 0x44E: case 0x423: case 0x42E: return MouthShape.u; // у ю
  }

  // Arabic (ar, ur) — long vowels + harakat
  switch (r) {
    case 0x627: case 0x622: case 0x623: case 0x625: case 0x671:
    case 0x64B: case 0x64E:
      return MouthShape.a;
    case 0x64A: case 0x649: case 0x64D: case 0x650: return MouthShape.i;
    case 0x648: case 0x64C: case 0x64F: return MouthShape.u;
  }

  // Indic scripts share the ISCII layout — the vowel codes sit at the
  // same offset inside every 0x80 block. Covers Devanagari (hi, mr),
  // Bengali, Tamil, Telugu, Kannada and Malayalam.
  final block = r & ~0x7F;
  if (block >= 0x900 && block <= 0xD80) {
    switch (r & 0x7F) {
      // dependent vowel signs
      case 0x3E: return MouthShape.a; // ा ா
      case 0x3F: case 0x40: return MouthShape.i; // ि ी
      case 0x41: case 0x42: case 0x43: case 0x44:
        return MouthShape.u; // ु ூ + vocalic ṛ
      case 0x45: case 0x46: case 0x47: return MouthShape.e; // ॅ ெ े
      case 0x48: return MouthShape.a; // ै
      case 0x49: case 0x4A: case 0x4B: return MouthShape.o; // ॉ ொ ो
      case 0x4C: return MouthShape.a; // ौ
      // independent vowels
      case 0x05: case 0x06: return MouthShape.a; // अ आ
      case 0x07: case 0x08: return MouthShape.i; // इ ई
      case 0x09: case 0x0A: case 0x0B: case 0x0C: case 0x0D:
        return MouthShape.u; // उ ऊ + rare vowels
      case 0x0E: case 0x0F: return MouthShape.e; // ऎ ए
      case 0x10: case 0x11: return MouthShape.a; // ऐ ऑ
      case 0x12: case 0x13: return MouthShape.o; // ऒ ओ
      case 0x14: return MouthShape.a; // औ
    }
  }
  return null;
}

/// Lip-closing consonants: m/b/p in Latin & Cyrillic, the labial row
/// (pa pha ba bha ma) at fixed ISCII offsets in Indic blocks, م/ب in
/// Arabic.
bool _isClosed(String cluster) {
  for (final r in cluster.runes) {
    switch (r) {
      case 0x6D: case 0x62: case 0x70: // m b p
      case 0x4D: case 0x42: case 0x50: // M B P
      case 0x43C: case 0x431: case 0x43F: // м б п
      case 0x41C: case 0x411: case 0x41F: // М Б П
      case 0x645: case 0x628: // م ب
        return true;
    }
    final block = r & ~0x7F;
    if (block >= 0x900 && block <= 0xD80 &&
        (r & 0x7F) >= 0x2A && (r & 0x7F) <= 0x2E) {
      return true; // प फ ब भ म row
    }
  }
  return false;
}

bool _isLetter(int r) {
  // Cheap "word character" test without regex unicode classes: anything
  // inside the letter/number blocks but not ASCII punctuation/space.
  if (r < 0x30) return false;
  if (r <= 0x39) return true; // digits
  if (r < 0x41) return false;
  if (r <= 0x7A) return true; // A-Z a-z (+ [\]^_` in the gap, harmless)
  if (r < 0xAA) return false; // Latin-1 punctuation
  return r != 0xAD && r != 0xB7 && r < 0xFE00;
}
