import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:xml/xml.dart';

import 'ist_time.dart';
import 'memory_service.dart';

class KnowledgeHit {
  final String source; // "note: <title>" | "doc: <name>"
  final String text;
  final double score;
  const KnowledgeHit(this.source, this.text, this.score);
}

/// Local document import + keyword retrieval over notes and documents.
/// Everything stays on-device; ranking is TF-IDF over ~900-char chunks.
class KnowledgeService {
  KnowledgeService._();
  static final KnowledgeService instance = KnowledgeService._();

  static const supportedExtensions = ['pdf', 'docx', 'txt', 'md'];
  static const _chunkSize = 900;
  static const _overlap = 150;

  MemoryService get _m => MemoryService.instance;

  List<_Indexed>? _cache;
  void invalidate() => _cache = null;

  // ---- import --------------------------------------------------------------

  /// Extracts text from [path], chunks it and stores it. Returns doc id.
  Future<int> importFile(String path) async {
    final name = p.basename(path);
    final text = _normalize(await extractText(path));
    if (text.trim().isEmpty) {
      throw StateError('No readable text found in $name');
    }
    final id = await _m.addDocument(name, text, chunk(text));
    invalidate();
    return id;
  }

  Future<String> extractText(String path) async {
    final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
    switch (ext) {
      case 'pdf':
        await pdfrxFlutterInitialize();
        final doc = await PdfDocument.openFile(path);
        try {
          final buf = StringBuffer();
          for (final page in doc.pages) {
            final t = await page.loadText();
            if (t != null) buf.writeln(t.fullText);
          }
          return buf.toString();
        } finally {
          await doc.dispose();
        }
      case 'docx':
        final archive = ZipDecoder().decodeBytes(await File(path).readAsBytes());
        final entry = archive.findFile('word/document.xml');
        final bytes = entry?.readBytes();
        if (bytes == null) return '';
        final xml = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
        final buf = StringBuffer();
        for (final para in xml.descendants
            .whereType<XmlElement>()
            .where((e) => e.name.local == 'p')) {
          final line = para.descendants
              .whereType<XmlElement>()
              .where((e) => e.name.local == 't')
              .map((e) => e.innerText)
              .join();
          if (line.trim().isNotEmpty) buf.writeln(line);
        }
        return buf.toString();
      default:
        return utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
    }
  }

  static String _normalize(String s) => s
      .replaceAll('\r', '')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  /// Splits text into overlapping chunks, preferring whitespace boundaries.
  static List<String> chunk(String text) {
    final out = <String>[];
    var start = 0;
    while (start < text.length) {
      var end = min(start + _chunkSize, text.length);
      if (end < text.length) {
        final ws = text.lastIndexOf(RegExp(r'\s'), end);
        if (ws > start + _chunkSize ~/ 2) end = ws;
      }
      out.add(text.substring(start, end).trim());
      if (end >= text.length) break;
      start = max(end - _overlap, start + 1);
    }
    return out.where((c) => c.isNotEmpty).toList();
  }

  // ---- search --------------------------------------------------------------

  static final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);
  static const _stop = {
    'the', 'a', 'an', 'is', 'are', 'was', 'were', 'of', 'to', 'in', 'on',
    'and', 'or', 'for', 'with', 'what', 'who', 'how', 'when', 'where',
    'which', 'my', 'me', 'i', 'you', 'it', 'this', 'that', 'do', 'does',
    'did', 'can', 'please', 'tell', 'about', 'from', 'be', 'at', 'as', 'by',
  };

  static List<String> tokenize(String s) => _word
      .allMatches(s.toLowerCase())
      .map((m) => m.group(0)!)
      .where((w) => w.length > 1 && !_stop.contains(w))
      .toList();

  Future<List<_Indexed>> _index() async {
    if (_cache != null) return _cache!;
    final items = <_Indexed>[];
    for (final n in await _m.listNotes()) {
      final text = '${n.title}\n${n.body}';
      for (final c in chunk(text)) {
        items.add(_Indexed(
            'note: ${n.title}, saved ${IstTime.date(n.created)} '
            '${IstTime.time(n.created)} IST',
            c,
            null));
      }
    }
    for (final c in await _m.allChunks()) {
      items.add(_Indexed('doc: ${c.docName}', c.text, c.docId));
    }
    return _cache = items;
  }

  /// Top [k] chunks for [query]; restrict to one document with [docId].
  Future<List<KnowledgeHit>> search(String query,
      {int k = 4, int? docId}) async {
    final terms = tokenize(query).toSet();
    if (terms.isEmpty) return [];
    var items = await _index();
    if (docId != null) items = items.where((i) => i.docId == docId).toList();
    if (items.isEmpty) return [];

    final df = <String, int>{};
    for (final it in items) {
      for (final t in terms) {
        if (it.tf.containsKey(t)) df[t] = (df[t] ?? 0) + 1;
      }
    }
    final n = items.length;
    final hits = <KnowledgeHit>[];
    for (final it in items) {
      var score = 0.0;
      var matched = 0;
      for (final t in terms) {
        final tf = it.tf[t];
        if (tf == null) continue;
        matched++;
        score += (1 + log(tf)) * log(1 + n / (df[t] ?? 1));
      }
      if (matched == 0) continue;
      // Favour chunks matching more distinct query terms.
      score *= matched / terms.length;
      hits.add(KnowledgeHit(it.source, it.text, score));
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(k).toList();
  }

  /// Formats hits as a context block for the LLM prompt.
  static String formatContext(List<KnowledgeHit> hits, {int maxChars = 2400}) {
    final buf = StringBuffer();
    var i = 1;
    for (final h in hits) {
      final remaining = maxChars - buf.length;
      if (remaining < 200) break;
      final t = h.text.length > remaining ? h.text.substring(0, remaining) : h.text;
      buf.writeln('[$i] (${h.source}) $t');
      i++;
    }
    return buf.toString().trim();
  }
}

class _Indexed {
  final String source;
  final String text;
  final int? docId;
  final Map<String, int> tf = {};
  _Indexed(this.source, this.text, this.docId) {
    for (final t in KnowledgeService.tokenize(text)) {
      tf[t] = (tf[t] ?? 0) + 1;
    }
  }
}
