import 'dart:async';
import 'dart:io';

import 'package:llamadart/llamadart.dart';

import '../models/app_language.dart';

/// llama.cpp-backed offline brain via llamadart.
///
/// History is owned by the caller (per conversation) so retrieved context
/// can be attached to the current turn only. All generation is serialized
/// through [_lock] — chat turns and background tasks never overlap.
class LlmService {
  LlamaEngine? _engine;
  Future<void> _lock = Future.value();

  bool get isLoaded => _engine != null;

  static const contextSize = 4096;

  /// Rough budget for history+prompt, leaving room for the reply.
  static const _promptCharBudget = 7000;

  static String systemPrompt({
    required String language,
    required String style,
    required String customInstructions,
    String now = '',
    List<String> memories = const [],
  }) {
    final b = StringBuffer();
    if (language != 'en') {
      // First in the prompt: small models weight the start most.
      final l = AppLanguages.byCode(language);
      b.write('IMPORTANT: Always reply only in ${l.name} (${l.nativeName}), '
          'even if earlier messages are in English. ');
    }
    b.write('You are Packet, a private on-device personal assistant. '
        'You run fully offline. ');
    if (now.isNotEmpty) {
      b.write('The current date and time in India is $now. '
          'Use it for anything about today, dates, time or ages. ');
    }
    b.write(switch (style) {
      'concise' => 'Answer in 1-3 short sentences. ',
      'detailed' => 'Give thorough, well-structured answers. ',
      'friendly' => 'Be warm and conversational, keep answers short. ',
      _ => 'Answer clearly and helpfully in a short paragraph. ',
    });
    b.write('Use plain text; simple "-" bullet lists are fine; no tables. ');
    if (customInstructions.trim().isNotEmpty) {
      b.write('User preferences: ${customInstructions.trim()} ');
    }
    if (memories.isNotEmpty) {
      b.write('\nThings the user asked you to remember (with when, IST):\n');
      for (final m in memories) {
        b.writeln('- $m');
      }
      b.write('Use these facts when relevant; never say you cannot '
          'remember them. ');
    }
    final l = AppLanguages.byCode(language);
    b.write('Write your answer in ${l.name} (${l.nativeName}), even if '
        'previous messages used another language. Keep words in the target '
        'language when giving language-learning examples.');
    return b.toString();
  }

  Future<void> loadModel(Directory modelDir, String fileName) async {
    final gguf = File('${modelDir.path}${Platform.pathSeparator}$fileName');
    if (!await gguf.exists()) {
      throw StateError('GGUF model not found: ${gguf.path}');
    }
    await unload();
    _engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(gguf.path)),
      params: const ModelParams(
        contextSize: contextSize,
        device: ComputeDevice.cpu,
        numberOfThreads: 4,
        useMmap: true,
      ),
    );
  }

  /// Streams a chat reply as text deltas.
  /// [history] is (role, text) oldest→newest, excluding [userText].
  /// [context] (retrieved notes/docs) is attached to this turn only.
  Stream<String> respond({
    required String system,
    required List<(String, String)> history,
    required String userText,
    String? context,
    String language = 'en',
    int maxTokens = 768,
  }) {
    var turn = context == null || context.isEmpty
        ? userText
        : 'Relevant information from my notes and documents:\n$context\n\n'
            'Using it only if relevant, answer: $userText';
    if (language != 'en') {
      // Tiny models ignore the system prompt's language rule once the
      // history is in English; a reminder on the latest turn sticks.
      final l = AppLanguages.byCode(language);
      turn = '$turn\n\n(Reply only in ${l.name} — ${l.nativeName}.)';
    }
    // Keep the newest history that fits the budget.
    var used = system.length + turn.length;
    final kept = <(String, String)>[];
    for (final m in history.reversed) {
      used += m.$2.length;
      if (used > _promptCharBudget || kept.length >= 12) break;
      kept.insert(0, m);
    }
    return _generate([
      LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
      for (final (role, text) in kept)
        LlamaChatMessage.fromText(
          role: role == 'user' ? LlamaChatRole.user : LlamaChatRole.assistant,
          text: text,
        ),
      LlamaChatMessage.fromText(role: LlamaChatRole.user, text: turn),
    ], maxTokens);
  }

  /// One-off instruction over [content] (summaries, extraction, compare…).
  Stream<String> task({
    required String instruction,
    required String content,
    String language = 'en',
    int maxTokens = 512,
  }) {
    final l = AppLanguages.byCode(language);
    final lang = language == 'en'
        ? ''
        : ' Write the answer in ${l.name} (${l.nativeName}).';
    return _generate([
      LlamaChatMessage.fromText(
        role: LlamaChatRole.system,
        text: 'You are a precise offline assistant that processes the '
            "user's private text. Use plain text.$lang",
      ),
      LlamaChatMessage.fromText(
        role: LlamaChatRole.user,
        text: '$instruction\n\n---\n$content\n---',
      ),
    ], maxTokens);
  }

  Future<String> collect(Stream<String> s) async {
    final b = StringBuffer();
    await for (final d in s) {
      b.write(d);
    }
    return b.toString().trim();
  }

  Stream<String> _generate(List<LlamaChatMessage> messages, int maxTokens) {
    final engine = _engine;
    if (engine == null) return Stream.error(StateError('LLM not loaded'));
    final out = StreamController<String>();
    final previous = _lock;
    final done = Completer<void>();
    _lock = done.future;
    () async {
      await previous;
      try {
        await for (final chunk in engine.create(
          messages,
          params: GenerationParams(maxTokens: maxTokens, temp: 0.7),
        )) {
          final d = chunk.text;
          if (d.isNotEmpty) out.add(d);
        }
      } catch (e, st) {
        out.addError(e, st);
      } finally {
        done.complete();
        await out.close();
      }
    }();
    return out.stream;
  }

  Future<void> unload() async {
    final engine = _engine;
    _engine = null;
    await engine?.unloadModel();
  }
}
