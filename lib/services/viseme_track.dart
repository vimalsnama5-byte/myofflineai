import 'package:characters/characters.dart';

/// The Papagayo / Preston Blair mouth chart — the classic 10 mouth
/// shapes used for 2D lip sync:
///
///  AI    open (a, i)            E     wide, teeth (e, ee)
///  O     round open (o)         U     small round (u, oo)
///  WQ    tight pucker (w, q)    L     open, tongue up (l, th)
///  MBP   lips pressed (m b p)   FV    lower lip under teeth (f v)
///  etc   relaxed consonants (c d g k n r s t x y z …)
///  rest  silence / pauses
enum MouthShape { ai, e, o, u, wq, l, mbp, fv, etc, rest }

/// Timed mouth shapes for one spoken sentence, sampled every [frameMs]
/// along with how far the mouth should open (0..1, from the audio).
class LipTimeline {
  final int frameMs;
  final List<MouthShape> shapes;
  final List<double> open;
  const LipTimeline(this.frameMs, this.shapes, this.open);

  int get durationMs => shapes.length * frameMs;
  bool get isEmpty => shapes.isEmpty;

  /// Shape + openness at [ms] into playback (rest once it has ended).
  (MouthShape, double) at(int ms) {
    final i = ms ~/ frameMs;
    if (i < 0 || i >= shapes.length) return (MouthShape.rest, 0);
    return (shapes[i], open[i]);
  }
}

/// One phoneme-ish unit from the text: a mouth shape and roughly how long
/// it takes to say relative to others. [pause] units sit in silences.
class _Unit {
  final MouthShape shape;
  final double weight;
  final bool pause;
  const _Unit(this.shape, this.weight, {this.pause = false});
}

/// Builds a Papagayo-style lip-sync timeline for [text] spoken over audio
/// whose loudness is [envelope] (one 0..1 value per [frameMs]).
///
/// Papagayo breaks text into phonemes and spreads them over the voice.
/// Here the text becomes Preston Blair mouth units (script-aware: Latin,
/// Cyrillic, Arabic and the Indic scripts), then the units are laid out
/// along the *voiced* parts of the audio — progress only advances while
/// sound is being made, so words line up with the speech and pauses in
/// the voice become closed "rest" mouths. Very short shapes are merged so
/// the mouth never flickers faster than an animator would draw it.
LipTimeline buildLipTimeline(String text, List<double> envelope,
    {int frameMs = 20}) {
  final n = envelope.length;
  if (n == 0) return LipTimeline(frameMs, const [], const []);

  // --- loudness → openness + voicing ------------------------------------
  final open = List<double>.filled(n, 0);
  var o = 0.0;
  for (var k = 0; k < n; k++) {
    // Lift normal speech (RMS sits well below peak), then smooth with a
    // fast attack / slower release.
    final target = (_sqrt(envelope[k]) * 1.3).clamp(0.0, 1.0);
    o += (target - o) * (target > o ? 0.7 : 0.35);
    open[k] = o;
  }
  const silence = 0.07;
  final voiced = [for (final v in envelope) v > silence];

  final units = _textUnits(text);
  if (units.isEmpty) {
    // No usable text — simple open/close from loudness.
    return LipTimeline(frameMs, [
      for (var k = 0; k < n; k++)
        voiced[k] ? (open[k] > 0.55 ? MouthShape.ai : MouthShape.etc)
            : MouthShape.rest,
    ], open);
  }

  // --- time-warp text units onto the voiced frames ----------------------
  // Each frame advances text progress by 1 when voiced, a little when
  // quiet (soft consonants), so pauses in the audio absorb no text.
  final adv = [for (final v in voiced) v ? 1.0 : 0.12];
  final totalAdv = adv.fold<double>(0, (a, b) => a + b);
  final speakW = units.fold<double>(
      0, (a, u) => a + (u.pause ? u.weight * 0.15 : u.weight));
  final ends = <double>[];
  var acc = 0.0;
  for (final u in units) {
    acc += u.pause ? u.weight * 0.15 : u.weight;
    ends.add(acc / speakW);
  }

  final shapes = List<MouthShape>.filled(n, MouthShape.rest);
  var progress = 0.0;
  var ui = 0;
  for (var k = 0; k < n; k++) {
    final mid = (progress + adv[k] / 2) / totalAdv;
    progress += adv[k];
    while (ui < units.length - 1 && mid > ends[ui]) {
      ui++;
    }
    final u = units[ui];
    shapes[k] = (!voiced[k] || u.pause) ? MouthShape.rest : u.shape;
  }

  _mergeShort(shapes, minFrames: (60 / frameMs).ceil());
  return LipTimeline(frameMs, shapes, open);
}

double _sqrt(double v) {
  if (v <= 0) return 0;
  var x = v < 1 ? 1.0 : v;
  for (var i = 0; i < 8; i++) {
    x = 0.5 * (x + v / x);
  }
  return x;
}

/// Removes runs shorter than [minFrames] (so the mouth never flickers
/// faster than an animator would draw it) by repeatedly folding the
/// shortest run into its longer neighbour. Lip closures (MBP) count as
/// longer than they are so they survive — a missed closure is the most
/// visible lip-sync error — and speech is never folded into silence.
void _mergeShort(List<MouthShape> s, {required int minFrames}) {
  final shapes = <MouthShape>[];
  final lens = <int>[];
  for (final x in s) {
    if (shapes.isNotEmpty && shapes.last == x) {
      lens[lens.length - 1]++;
    } else {
      shapes.add(x);
      lens.add(1);
    }
  }
  int score(int i) => lens[i] + (shapes[i] == MouthShape.mbp ? 2 : 0);
  while (shapes.length > 1) {
    var best = -1;
    for (var i = 0; i < shapes.length; i++) {
      if (score(i) < minFrames && (best < 0 || score(i) < score(best))) {
        best = i;
      }
    }
    if (best < 0) break;
    final left = best - 1, right = best + 1;
    int into;
    if (left < 0) {
      into = right;
    } else if (right >= shapes.length) {
      into = left;
    } else {
      final lRest = shapes[left] == MouthShape.rest;
      final rRest = shapes[right] == MouthShape.rest;
      if (lRest != rRest && shapes[best] != MouthShape.rest) {
        into = lRest ? right : left; // keep speech out of silences
      } else {
        into = lens[left] >= lens[right] ? left : right;
      }
    }
    lens[into] += lens[best];
    shapes.removeAt(best);
    lens.removeAt(best);
    // Neighbours may now be the same shape — join them.
    final j = into > best ? into - 1 : into;
    for (final k in [j - 1, j]) {
      if (k >= 0 && k + 1 < shapes.length && shapes[k] == shapes[k + 1]) {
        lens[k] += lens[k + 1];
        shapes.removeAt(k + 1);
        lens.removeAt(k + 1);
      }
    }
  }
  var o = 0;
  for (var i = 0; i < shapes.length; i++) {
    for (var k = 0; k < lens[i]; k++) {
      s[o++] = shapes[i];
    }
  }
  // Hold every lip closure for at least [minFrames] so it fully reads.
  for (var i = 0; i < s.length; i++) {
    if (s[i] != MouthShape.mbp || (i > 0 && s[i - 1] == MouthShape.mbp)) {
      continue;
    }
    var j = i;
    while (j < s.length && s[j] == MouthShape.mbp) {
      j++;
    }
    for (var k = j; k < i + minFrames && k < s.length; k++) {
      s[k] = MouthShape.mbp;
    }
  }
}

// --- text → Preston Blair units ------------------------------------------

List<_Unit> _textUnits(String text) {
  final out = <_Unit>[];
  final lower = text.toLowerCase();
  final chars = lower.characters.toList();
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    final next = i + 1 < chars.length ? chars[i + 1] : '';
    final r = c.runes.first;

    // Whitespace / punctuation.
    if (_isPause(r)) {
      out.add(const _Unit(MouthShape.rest, 1.0, pause: true));
      continue;
    }
    if (!_isLetter(r)) {
      if (out.isNotEmpty && !out.last.pause) {
        out.add(const _Unit(MouthShape.rest, 0.3, pause: true));
      }
      continue;
    }

    // Latin with English-style digraphs.
    if (r < 0x250) {
      final pair = c + next;
      MouthShape? digraph = switch (pair) {
        'th' => MouthShape.l,
        'oo' || 'ou' || 'ew' => MouthShape.wq,
        'ee' || 'ea' || 'ie' => MouthShape.e,
        'ch' || 'sh' || 'ck' || 'ng' => MouthShape.etc,
        'ph' => MouthShape.fv,
        'wh' => MouthShape.wq,
        _ => null,
      };
      if (digraph != null) {
        final vowel = digraph == MouthShape.e || digraph == MouthShape.wq;
        out.add(_Unit(digraph, vowel ? 1.1 : 0.6));
        i++;
        continue;
      }
      out.add(_latin(c));
      continue;
    }

    // Cyrillic.
    if (r >= 0x400 && r <= 0x4FF) {
      out.add(_cyrillic(r));
      continue;
    }

    // Arabic / Urdu.
    if (r >= 0x600 && r <= 0x6FF) {
      out.addAll(_arabic(c));
      continue;
    }

    // Indic (Devanagari, Bengali, Tamil, Telugu, Kannada, Malayalam…).
    if (r >= 0x900 && r <= 0xDFF) {
      out.addAll(_indic(c));
      continue;
    }

    // CJK and other scripts: one open-close syllable per character.
    out
      ..add(const _Unit(MouthShape.etc, 0.4))
      ..add(const _Unit(MouthShape.ai, 0.8));
  }
  // Drop trailing pauses.
  while (out.isNotEmpty && out.last.pause) {
    out.removeLast();
  }
  return out;
}

bool _isPause(int r) =>
    r == 0x2C || r == 0x2E || r == 0x3B || r == 0x3A || r == 0x21 ||
    r == 0x3F || r == 0x2026 || r == 0x964 || r == 0x965 || r == 0x60C ||
    r == 0x61F || r == 0x3002 || r == 0xFF0C || r == 0x0A;

bool _isLetter(int r) {
  if (r < 0x30) return false;
  if (r <= 0x39) return true; // digits are spoken
  if (r < 0x41) return false;
  if (r <= 0x5A) return true;
  if (r < 0x61) return false;
  if (r <= 0x7A) return true;
  if (r < 0xC0) return false;
  return r != 0xD7 && r != 0xF7 && r < 0xFE00 && !(r >= 0x2000 && r < 0x2C00);
}

_Unit _latin(String c) {
  const ai = 'aàáâäãåāăąi' 'ìíîïĩīĭ';
  const e = 'eèéêëēĕėęěy';
  const o = 'oòóôöõōŏőø';
  const u = 'uùúûüũūŭůű';
  if (ai.contains(c)) return const _Unit(MouthShape.ai, 1.0);
  if (e.contains(c)) return const _Unit(MouthShape.e, 1.0);
  if (o.contains(c)) return const _Unit(MouthShape.o, 1.0);
  if (u.contains(c)) return const _Unit(MouthShape.u, 1.0);
  switch (c) {
    case 'm' || 'b' || 'p':
      return const _Unit(MouthShape.mbp, 0.6);
    case 'f' || 'v':
      return const _Unit(MouthShape.fv, 0.55);
    case 'l':
      return const _Unit(MouthShape.l, 0.55);
    case 'w' || 'q':
      return const _Unit(MouthShape.wq, 0.6);
    case '0' || '1' || '2' || '3' || '4' || '5' || '6' || '7' || '8' || '9':
      // Digits are whole words when spoken.
      return const _Unit(MouthShape.ai, 2.0);
  }
  return const _Unit(MouthShape.etc, 0.5);
}

_Unit _cyrillic(int r) {
  final l = r >= 0x410 && r <= 0x42F ? r + 0x20 : (r == 0x401 ? 0x451 : r);
  switch (l) {
    case 0x430: case 0x44F: case 0x438: case 0x44B: // а я и ы
      return const _Unit(MouthShape.ai, 1.0);
    case 0x435: case 0x44D: case 0x439: // е э й
      return const _Unit(MouthShape.e, 1.0);
    case 0x43E: case 0x451: // о ё
      return const _Unit(MouthShape.o, 1.0);
    case 0x443: case 0x44E: // у ю
      return const _Unit(MouthShape.u, 1.0);
    case 0x43C: case 0x431: case 0x43F: // м б п
      return const _Unit(MouthShape.mbp, 0.6);
    case 0x444: case 0x432: // ф в
      return const _Unit(MouthShape.fv, 0.55);
    case 0x43B: // л
      return const _Unit(MouthShape.l, 0.55);
  }
  return const _Unit(MouthShape.etc, 0.5);
}

List<_Unit> _arabic(String cluster) {
  final out = <_Unit>[];
  for (final r in cluster.runes) {
    switch (r) {
      case 0x627: case 0x622: case 0x623: case 0x625: case 0x671: case 0x64E:
        out.add(const _Unit(MouthShape.ai, 1.0));
      case 0x64A: case 0x649: case 0x650: case 0x6CC: case 0x6D2:
        out.add(const _Unit(MouthShape.e, 1.0));
      case 0x648: case 0x64F:
        out.add(const _Unit(MouthShape.u, 1.0));
      case 0x645: case 0x628: case 0x67E:
        out.add(const _Unit(MouthShape.mbp, 0.6));
      case 0x641: case 0x6A4:
        out.add(const _Unit(MouthShape.fv, 0.55));
      case 0x644:
        out.add(const _Unit(MouthShape.l, 0.55));
      default:
        if (r >= 0x621 && r <= 0x64A || r >= 0x679 && r <= 0x6D5) {
          // Consonant followed by an unwritten short vowel.
          out
            ..add(const _Unit(MouthShape.etc, 0.45))
            ..add(const _Unit(MouthShape.ai, 0.5));
        }
    }
  }
  return out;
}

/// Indic scripts share the ISCII layout: each script's letters sit at the
/// same offset inside its 0x80 block, so one table covers Devanagari,
/// Bengali, Gurmukhi, Gujarati, Odia, Tamil, Telugu, Kannada and Malayalam.
List<_Unit> _indic(String cluster) {
  final out = <_Unit>[];
  var pendingConsonant = false;
  for (final r in cluster.runes) {
    final off = r & 0x7F;
    // Independent vowels.
    final v = _indicVowel(off, dependent: false);
    if (v != null && off < 0x15) {
      out.add(_Unit(v, 1.0));
      pendingConsonant = false;
      continue;
    }
    // Consonants.
    if (off >= 0x15 && off <= 0x39 || off >= 0x58 && off <= 0x5F) {
      if (pendingConsonant) {
        out.add(const _Unit(MouthShape.ai, 0.7)); // inherent "a"
      }
      out.add(_Unit(_indicConsonant(off), 0.5));
      pendingConsonant = true;
      continue;
    }
    // Dependent vowel signs replace the inherent "a".
    final dv = _indicVowel(off, dependent: true);
    if (dv != null) {
      out.add(_Unit(dv, 1.0));
      pendingConsonant = false;
      continue;
    }
    if (off == 0x4D) {
      pendingConsonant = false; // virama: no vowel
      continue;
    }
    if (off == 0x02 || off == 0x01) {
      // Anusvara / candrabindu — nasal close.
      if (pendingConsonant) out.add(const _Unit(MouthShape.ai, 0.7));
      pendingConsonant = false;
      out.add(const _Unit(MouthShape.etc, 0.35));
      continue;
    }
  }
  if (pendingConsonant) out.add(const _Unit(MouthShape.ai, 0.7));
  return out;
}

MouthShape? _indicVowel(int off, {required bool dependent}) {
  if (dependent) {
    return switch (off) {
      0x3E => MouthShape.ai, // ा
      0x3F || 0x40 => MouthShape.e, // ि ी ("ee" → E mouth)
      0x41 || 0x42 => MouthShape.u, // ु ू
      0x43 || 0x44 => MouthShape.etc, // ृ
      0x45 || 0x46 || 0x47 => MouthShape.e, // ॅ ॆ े
      0x48 => MouthShape.ai, // ै
      0x49 || 0x4A || 0x4B => MouthShape.o, // ॉ ॊ ो
      0x4C => MouthShape.o, // ौ
      0x57 => MouthShape.o, // Tamil/Malayalam au length mark
      _ => null,
    };
  }
  return switch (off) {
    0x05 || 0x06 => MouthShape.ai, // अ आ
    0x07 || 0x08 => MouthShape.e, // इ ई
    0x09 || 0x0A => MouthShape.u, // उ ऊ
    0x0B || 0x0C => MouthShape.etc, // ऋ ऌ
    0x0D || 0x0E || 0x0F => MouthShape.e, // ऍ ऎ ए
    0x10 => MouthShape.ai, // ऐ
    0x11 || 0x12 || 0x13 || 0x14 => MouthShape.o, // ऑ ऒ ओ औ
    _ => null,
  };
}

MouthShape _indicConsonant(int off) {
  if (off >= 0x2A && off <= 0x2E) return MouthShape.mbp; // प फ ब भ म
  if (off == 0x35) return MouthShape.fv; // व
  if (off >= 0x32 && off <= 0x34) return MouthShape.l; // ल ळ ऴ
  if (off == 0x5E) return MouthShape.fv; // फ़
  return MouthShape.etc;
}
