import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:thermion_flutter/thermion_flutter.dart' show ThermionViewer;

import '../models/app_language.dart';
import '../models/model_catalog.dart';
import 'app_settings.dart';
import 'avatar_controller.dart';
import 'knowledge_service.dart';
import 'llm_service.dart';
import 'ist_time.dart';
import 'memory_service.dart';
import 'model_manager.dart';
import 'phone_capture.dart';
import 'stt_service.dart';
import 'strings.dart';
import 'tts_service.dart';

enum AssistantState { initializing, ready, listening, thinking, speaking, error }

class TranscriptEntry {
  final String role;
  final String text;
  const TranscriptEntry(this.role, this.text);
}

/// Coordinates chat, voice, memory and the offline knowledge features:
/// mic → Whisper → (notes/docs retrieval) → llama.cpp → Piper → avatar.
class AssistantController extends ChangeNotifier {
  final stt = SttService();
  final llm = LlmService();
  final tts = TtsService();
  final avatar = AvatarController();

  MemoryService get _m => MemoryService.instance;
  KnowledgeService get _k => KnowledgeService.instance;
  AppSettings get _settings => AppSettings.instance;

  AssistantState state = AssistantState.initializing;
  String status = Strings.t('starting');
  String? error;
  String? avatarError;
  String? partialReply;
  final transcript = <TranscriptEntry>[];
  final logs = <String>[];
  double micLevel = 0;

  int? conversationId;
  String conversationTitle = '';
  List<Conversation> conversations = [];

  /// True while a background task (summary, extraction…) is generating.
  bool taskRunning = false;

  /// True while recording a voice note (separate from chat listening).
  bool recordingNote = false;
  bool _openingMic = false;

  /// Bumped whenever notes/tasks/documents change so list screens refetch
  /// only when needed (not on every mic-level tick).
  int dataVersion = 0;

  void bumpData() {
    dataVersion++;
    notifyListeners();
  }

  Future<void> importDocument(String path) async {
    await _k.importFile(path);
    bumpData();
  }

  Future<void> deleteDocument(int id) async {
    await _m.deleteDocument(id);
    _k.invalidate();
    bumpData();
  }

  StreamSubscription<void>? _playbackSub;
  File? _logFile;

  /// Completes when init() finishes (success or error) — the avatar waits
  /// on this so heavy native work never runs concurrently with model loads.
  final initDone = Completer<void>();

  bool get isReady => state == AssistantState.ready;

  void log(String message) {
    final line =
        '${IstTime.clock(IstTime.nowMs)}  $message';
    logs.add(line);
    if (logs.length > 200) logs.removeAt(0);
    unawaited(_logFile?.writeAsString('$line\n', mode: FileMode.append));
  }

  void _fail(String phase, Object e,
      {AssistantState next = AssistantState.ready}) {
    log('$phase failed: $e');
    error = '$phase: $e';
    status = '${Strings.t('error')} — $phase';
    state = next;
    notifyListeners();
  }

  // ---- lifecycle -----------------------------------------------------------

  /// [safeMode] skips the TTS load — used when the previous run crashed
  /// during init, so the UI opens and the voice can be changed in
  /// Settings instead of crash-looping on the same bad voice.
  Future<void> init({bool safeMode = false}) async {
    try {
      await _m.init();
      _language =
          AppLanguages.byCode(await _m.getPref('language') ?? 'en').code;
      Strings.lang = _language;
      voiceOutput = (await _m.getPref('voiceOutput')) != '0';
      final docs = await getApplicationDocumentsDirectory();
      _logFile = File('${docs.path}/packet_ai.log');
      await File('${docs.path}/.init_in_progress').create(recursive: true);
      log('init() started');

      await refreshConversations();
      if (conversations.isNotEmpty) {
        await openConversation(conversations.first.id);
      }

      await _loadModels(skipTts: safeMode);
      try {
        await File('${docs.path}/.init_in_progress').delete();
        log('init() complete');
      } catch (_) {}
    } catch (e) {
      _fail('Startup', e, next: AssistantState.error);
    } finally {
      if (!initDone.isCompleted) initDone.complete();
    }
  }

  Future<void> _loadModels({bool skipTts = false}) async {
    state = AssistantState.initializing;
    for (final kind in ModelManager.requiredKinds) {
      if (await ModelManager.instance.activeSpec(kind) == null) {
        state = AssistantState.error;
        error = '${kind.name}: ${Strings.t('missing_model')}';
        notifyListeners();
        return;
      }
    }
    status = Strings.t('load_stt');
    notifyListeners();
    await _loadStt();

    if (skipTts) {
      log('Safe mode: TTS skipped — pick a voice in Settings');
    } else {
      status = Strings.t('load_tts');
      notifyListeners();
      await _configureVoice(_language);
    }

    status = Strings.t('load_llm');
    notifyListeners();
    log('Loading LLM');
    final spec = (await ModelManager.instance.selectedSpec(ModelKind.llm))!;
    await llm.loadModel(await _installDirFor(ModelKind.llm), spec.fileName);
    log('LLM ready');

    status = Strings.t('ready');
    state = AssistantState.ready;
    error = null;
    notifyListeners();
  }

  /// Reload models after a selection change in Settings (no app restart).
  Future<void> reloadModels() async {
    _inputEpoch++;
    if (stt.isListening) await stt.cancel();
    await tts.stop();
    try {
      await _loadModels();
    } catch (e) {
      _fail('Reload', e, next: AssistantState.error);
    }
  }

  Future<Directory> _installDirFor(ModelKind kind) async =>
      (await ModelManager.instance
          .installDir((await ModelManager.instance.selectedSpec(kind))!))!;

  Future<void> _loadStt() async {
    _localSttReady = false;
    log('Loading STT');
    stt.onSilenceTimeout = () {
      if (state == AssistantState.listening && !recordingNote) {
        unawaited(finishListening(automatic: true));
      } else if (recordingNote && !taskRunning) {
        unawaited(stopVoiceNote(automatic: true));
      }
    };
    stt.onLevel = (level) {
      micLevel = level;
      notifyListeners();
    };
    if (!_settings.preferDeviceInput) await _ensureLocalStt();
    log('STT ready (lang=$_language)');
  }

  bool _localSttReady = false;
  int _inputEpoch = 0;

  Future<void> _ensureLocalStt() async {
    if (_localSttReady) return;
    // Best downloaded recogniser for the language (IndicConformer for its
    // own language, else Whisper); a suitable user pick is kept.
    await _matchSttToLanguage(_language);
    final spec = await ModelManager.instance.activeSpec(ModelKind.stt);
    if (spec == null ||
        (spec.id == 'whisper-tiny-en' && _language != 'en') ||
        (spec.id.startsWith('indic-') && spec.id != 'indic-$_language')) {
      return;
    }
    await stt.loadModel(await _installDirFor(ModelKind.stt),
        language: AppLanguages.byCode(_language).whisper);
    _localSttReady = true;
  }

  Future<bool> _startInput({bool note = false}) async {
    if (_settings.preferDeviceInput && await stt.systemAvailable) {
      return stt.startSystem(TtsService.localeFor(_language));
    }
    await _ensureLocalStt();
    if (!_localSttReady) throw StateError(Strings.t('input_missing'));
    return stt.startListening(autoStop: !note);
  }

  /// Null means the system engine failed before producing text and the
  /// same mic tap is now recording with the downloaded recognizer.
  Future<String?> _finishInput({required bool automatic, bool note = false}) async {
    final epoch = _inputEpoch;
    try {
      return await stt.stopAndTranscribe();
    } on PhoneInputFailure catch (e) {
      log('Device STT ($language): $e');
      if (e.androidCode == 9) throw StateError(Strings.t('mic_denied'));
      if (!automatic || epoch != _inputEpoch) rethrow;
      await _ensureLocalStt();
      if (epoch != _inputEpoch) return '';
      if (!_localSttReady) throw StateError('$e. ${Strings.t('input_missing')}');
      if (!await stt.startListening(autoStop: !note)) {
        throw StateError(Strings.t('mic_denied'));
      }
      if (epoch != _inputEpoch) {
        await stt.cancel();
        return '';
      }
      log('Device STT unavailable; listening with downloaded model');
      return null;
    }
  }

  // ---- preferences ---------------------------------------------------------

  String _language = 'en';
  String get language => _language;

  /// When false, replies are text-only (no TTS/lip sync).
  bool voiceOutput = true;

  Future<void> setVoiceOutput(bool v) async {
    voiceOutput = v;
    await _m.setPref('voiceOutput', v ? '1' : '0');
    notifyListeners();
  }

  /// Switch language: UI strings, Whisper language and the reply language
  /// all follow. If an installed TTS voice speaks the new language it is
  /// selected automatically (a wrong-language voice would read gibberish).
  Future<void> setLanguage(String code) async {
    if (!AppLanguages.isSupported(code) || code == _language) return;
    _language = code;
    Strings.lang = code;
    if (isReady) status = Strings.t('ready');
    _settings.refresh();
    notifyListeners();
    await _m.setPref('language', code);
    log('Language -> $code');

    // Stop every in-flight native op BEFORE freeing the recognizer/TTS —
    // freeing while a decode/synthesis/playback is running is a native
    // crash. The recognizer+voice reload below still takes a moment
    // (native model loads are synchronous).
    if (stt.isListening || recordingNote) await stt.cancel();
    recordingNote = false;
    await interrupt();

    try {
      await _loadStt();
    } catch (e) {
      log('STT reload failed: $e');
    }
    await _configureVoice(code);
    _settings.refresh();
    notifyListeners();
  }

  /// Selects the best downloaded speech recogniser for [code]: the
  /// AI4Bharat IndicConformer model for that Indian language, otherwise
  /// Whisper (English-only for English, multilingual for the rest). An
  /// IndicConformer model only understands its own language, so it is
  /// swapped out when the language changes.
  Future<void> _matchSttToLanguage(String code, {bool force = false}) async {
    final mm = ModelManager.instance;
    final sel = await mm.activeSpec(ModelKind.stt);
    // Keep a recogniser the user picked as long as it understands [code];
    // a language change ([force]) re-picks the best one.
    if (!force &&
        sel != null &&
        (sel.id == 'indic-$code' ||
            sel.id == 'whisper-tiny-multi' ||
            (sel.id == 'whisper-tiny-en' && code == 'en'))) {
      return;
    }
    final prefs = [
      'indic-$code',
      if (code == 'en') 'whisper-tiny-en',
      'whisper-tiny-multi',
    ];
    for (final id in prefs) {
      final spec =
          specsFor(ModelKind.stt).where((s) => s.id == id).firstOrNull;
      if (spec == null || !await mm.isInstalled(spec)) continue;
      if (spec.id != sel?.id) {
        await mm.select(ModelKind.stt, spec.id);
        log('Speech input -> ${spec.name} ($code)');
      }
      return;
    }
    // Nothing better downloaded — keep the current recogniser.
  }

  /// True when the phone has no voice for the current language (and no
  /// downloaded voice matches) — Settings shows how to install one.
  bool deviceVoiceMissing = false;

  /// Picks the voice for [code]:
  /// 1. a downloaded Piper voice for that language (unless the user
  ///    prefers the phone's voice), else
  /// 2. the phone's own text-to-speech voice, which covers every major
  ///    Indian language.
  /// A wrong-language voice is never used — it would read gibberish.
  Future<void> _configureVoice(String code) async {
    deviceVoiceMissing = false;
    if (_settings.preferDeviceVoice) {
      try {
        if (await tts.useDeviceVoice(code)) return;
      } catch (e) {
        log('Phone voice unavailable: $e');
      }
    }
    final sel = await ModelManager.instance.activeSpec(ModelKind.tts);
    ModelSpec? pick = sel?.lang == code ? sel : null;
    if (pick == null) {
      for (final v in AppLanguages.voices(code)) {
        if (await ModelManager.instance.isInstalled(v)) {
          pick = v;
          break;
        }
      }
    }
    if (pick != null) {
      try {
        if (pick.id != sel?.id) {
          await ModelManager.instance.select(ModelKind.tts, pick.id);
        }
        await tts.loadModel(await _installDirFor(ModelKind.tts));
        log('Voice -> ${pick.name} (downloaded, $code)');
        return;
      } catch (e) {
        log('Downloaded voice failed, using phone voice: $e');
      }
    }
    if (_settings.preferDeviceVoice) {
      deviceVoiceMissing = true;
      return;
    }
    try {
      final ok = await tts.useDeviceVoice(code);
      deviceVoiceMissing = !ok;
      log(ok
          ? 'Voice -> phone TTS (${TtsService.localeFor(code)})'
          : 'No phone voice for $code — install it in system TTS settings');
    } catch (e) {
      deviceVoiceMissing = true;
      log('Phone TTS unavailable: $e');
    }
  }

  /// Re-picks speech input + output after the built-in voice preference
  /// changes. Turning it off needs a downloaded speech model; if none is
  /// installed the assistant reports it (Settings → Ears to download).
  Future<void> refreshVoice() async {
    if (recordingNote) {
      await stt.cancel();
      recordingNote = false;
    }
    await interrupt();
    try {
      await _loadStt();
    } catch (e) {
      log('Speech input unavailable: $e');
    }
    await _configureVoice(_language);
    notifyListeners();
  }

  /// System prompt with the current IST date/time and the user's saved
  /// "remember …" facts, so memory works even when keyword search misses.
  Future<String> _buildSystem() async {
    var memories = const <String>[];
    try {
      final notes = await _m.listNotes(kinds: const ['memory']);
      var budget = 1500;
      memories = [
        for (final n in notes.take(20))
          if ((budget -= n.body.length + 30) > 0)
            '${n.body.trim()} (saved ${IstTime.short(n.created)})',
      ];
    } catch (e) {
      log('Memory load failed: $e');
    }
    return LlmService.systemPrompt(
      language: _language,
      style: _settings.responseStyle,
      customInstructions: _settings.customInstructions,
      now: IstTime.full(IstTime.nowMs),
      memories: memories,
    );
  }

  static final _todayRe = RegExp(
      r'\b(today|tonight|this morning)\b|आज|இன்று|ఈరోజు|ಇಂದು|ഇന്ന്|আজ',
      caseSensitive: false);
  static final _yesterdayRe = RegExp(
      r'\byesterday\b|कल|நேற்று|నిన్న|ನಿನ್ನೆ|ഇന്നലെ|গতকাল',
      caseSensitive: false);

  /// Notes saved on the IST day the user refers to ("what did I note
  /// today / yesterday?") — keyword search can't match those words.
  Future<String?> _dayContext(String userText) async {
    final int dayOffset;
    if (_yesterdayRe.hasMatch(userText)) {
      dayOffset = -1;
    } else if (_todayRe.hasMatch(userText)) {
      dayOffset = 0;
    } else {
      return null;
    }
    final from = IstTime.startOfDay(IstTime.nowMs, dayOffset: dayOffset);
    final to = IstTime.startOfDay(IstTime.nowMs, dayOffset: dayOffset + 1);
    final notes = (await _m.listNotes(since: from))
        .where((n) => n.created < to && n.kind != 'summary')
        .take(12)
        .toList();
    if (notes.isEmpty) return null;
    final b = StringBuffer();
    for (final n in notes) {
      final body =
          n.body.length > 300 ? '${n.body.substring(0, 300)}…' : n.body;
      b.writeln('- [${IstTime.time(n.created)} IST, ${n.kind}] '
          '${n.title}: $body');
    }
    return 'Notes saved ${dayOffset == 0 ? 'today' : 'yesterday'} '
        '(${IstTime.date(from)}):\n$b';
  }

  // ---- conversations -------------------------------------------------------

  Future<void> refreshConversations({String query = ''}) async {
    conversations = await _m.listConversations(query: query);
    notifyListeners();
  }

  Future<void> openConversation(int id) async {
    conversationId = id;
    conversationTitle =
        conversations.where((c) => c.id == id).firstOrNull?.title ?? '';
    final msgs = await _m.messagesFor(id);
    transcript
      ..clear()
      ..addAll(msgs.map((m) => TranscriptEntry(m.role, m.text)));
    notifyListeners();
  }

  /// Starts an empty chat; the DB row is created on the first message.
  void newConversation() {
    conversationId = null;
    conversationTitle = '';
    transcript.clear();
    notifyListeners();
  }

  Future<void> renameConversation(int id, String title) async {
    await _m.renameConversation(id, title);
    if (id == conversationId) conversationTitle = title;
    await refreshConversations();
  }

  Future<void> deleteConversation(int id) async {
    await _m.deleteConversation(id);
    if (id == conversationId) newConversation();
    await refreshConversations();
  }

  Future<int> _ensureConversation(String firstMessage) async {
    if (conversationId != null) return conversationId!;
    final title = firstMessage.length > 40
        ? '${firstMessage.substring(0, 40)}…'
        : firstMessage;
    conversationId = await _m.createConversation(title);
    conversationTitle = title;
    await refreshConversations();
    return conversationId!;
  }

  Future<void> clearMemory() async {
    await _m.clearHistory();
    newConversation();
    await refreshConversations();
  }

  // ---- chat ----------------------------------------------------------------

  bool get canSend =>
      (state == AssistantState.ready || state == AssistantState.error) &&
      !_openingMic &&
      !taskRunning &&
      !recordingNote &&
      !_generating &&
      llm.isLoaded;

  Future<void> sendText(String text) async {
    final t = text.trim();
    if (t.isEmpty || !canSend) return;
    state = AssistantState.thinking;
    status = Strings.t('thinking');
    notifyListeners();
    await _runTurn(t);
  }

  Future<void> toggleMic() async {
    if (state == AssistantState.listening) {
      await finishListening();
    } else if (state == AssistantState.speaking) {
      await interrupt();
    } else if (canSend) {
      await startListening();
    }
  }

  Future<void> startListening() async {
    if (!canSend) return;
    _openingMic = true;
    error = null;
    bool ok;
    try {
      ok = await _startInput();
    } catch (e) {
      _fail('Microphone', e, next: AssistantState.error);
      return;
    } finally {
      _openingMic = false;
    }
    if (!ok) {
      state = AssistantState.error;
      error = Strings.t('mic_denied');
      status = Strings.t('mic_denied');
      notifyListeners();
      return;
    }
    state = AssistantState.listening;
    status = Strings.t('listening');
    notifyListeners();
    unawaited(avatar.poke());
  }

  Future<void> finishListening({bool automatic = false}) async {
    if (state != AssistantState.listening) return;
    final epoch = _inputEpoch;
    state = AssistantState.thinking;
    status = Strings.t('transcribing');
    notifyListeners();
    String? text;
    try {
      text = await _finishInput(automatic: automatic);
    } catch (e) {
      if (epoch != _inputEpoch) return;
      _fail('Transcribe', e, next: AssistantState.error);
      return;
    }
    if (epoch != _inputEpoch) return;
    if (text == null) {
      state = AssistantState.listening;
      status = Strings.t('listening');
      notifyListeners();
      return;
    }
    if (text.isEmpty) {
      state = AssistantState.ready;
      status = Strings.t('didnt_catch');
      notifyListeners();
      return;
    }
    await _runTurn(text);
  }

  Future<void> interrupt() async {
    _inputEpoch++;
    _speechGen++; // drops queued sentences and stale enqueues
    _speechQueue.clear();
    await tts.stop();
    await avatar.stopSpeaking();
    if (!recordingNote) await stt.cancel();
    // If the reply is still being written, keep "thinking" until it lands.
    state = _generating ? AssistantState.thinking : AssistantState.ready;
    status = Strings.t(_generating ? 'thinking' : 'ready');
    notifyListeners();
  }

  static final _rememberRe = RegExp(
      r'^\s*(please\s+)?(remember|note that|நினைவில் வை|நினைவில் கொள்)[\s:,]+(.+)$',
      caseSensitive: false,
      dotAll: true);

  Future<void> _runTurn(String userText) async {
    final history = transcript.map((e) => (e.role, e.text)).toList();
    final convId = await _ensureConversation(userText);
    transcript.add(TranscriptEntry('user', userText));
    await _m.addMessage(convId, 'user', userText);
    notifyListeners();

    final gen = ++_speechGen;

    // "Remember …" — store directly to personal memory, no LLM needed.
    final remember = _rememberRe.firstMatch(userText);
    if (remember != null) {
      final fact = remember.group(3)!.trim();
      await saveNote(fact, kind: 'memory');
      await _finishReply(convId, Strings.t('remembered'), gen: gen);
      return;
    }

    String? context;
    if (_settings.useKnowledge) {
      try {
        final hits = await _k.search(userText);
        if (hits.isNotEmpty) context = KnowledgeService.formatContext(hits);
        if (context != null) log('Knowledge: ${hits.length} hits');
      } catch (e) {
        log('Knowledge search failed: $e');
      }
      try {
        final day = await _dayContext(userText);
        if (day != null) context = context == null ? day : '$day\n$context';
      } catch (e) {
        log('Day notes failed: $e');
      }
    }
    final system = await _buildSystem();

    String reply;
    _generating = true;
    // Text not yet handed to TTS (spoken sentence by sentence as it streams).
    var unspoken = '';
    try {
      final buf = StringBuffer();
      partialReply = '';
      await for (final delta in llm.respond(
        system: system,
        history: history,
        userText: userText,
        context: context,
        language: _language,
      )) {
        buf.write(delta);
        partialReply = buf.toString();
        if (voiceOutput && gen == _speechGen) {
          unspoken += delta;
          final (ready, rest) = _splitSpeakable(unspoken);
          if (ready.isNotEmpty) {
            _enqueueSpeech(ready, gen);
            unspoken = rest;
          }
        }
        notifyListeners();
      }
      reply = buf.toString().trim();
    } catch (e) {
      _generating = false;
      partialReply = null;
      _fail('Brain', e);
      return;
    } finally {
      partialReply = null;
    }
    if (reply.isEmpty) {
      reply = Strings.t('no_answer');
      unspoken = reply;
    }
    if (voiceOutput) _enqueueSpeech(unspoken, gen);
    await _finishReply(convId, reply, gen: gen, alreadyQueued: true);
  }

  Future<void> _finishReply(int convId, String reply,
      {required int gen, bool alreadyQueued = false}) async {
    transcript.add(TranscriptEntry('assistant', reply));
    await _m.addMessage(convId, 'assistant', reply);
    if (voiceOutput && !alreadyQueued) _enqueueSpeech(reply, gen);
    _generating = false;
    if (gen != _speechGen && !_speechWorkerRunning) {
      // Speech was stopped mid-reply — just return to ready.
      state = AssistantState.ready;
      status = Strings.t('ready');
      notifyListeners();
      return;
    }
    _finishIfIdle(gen);
  }

  // ---- streaming speech ------------------------------------------------------

  final _speechQueue = <String>[];
  bool _speechWorkerRunning = false;
  bool _generating = false;
  int _speechGen = 0;
  int _speechSlot = 0;

  static final _sentenceEnd = RegExp(r'[.!?।]["”’)]*\s|\n');

  /// Splits [text] into (complete sentences worth speaking now, remainder).
  /// Short fragments wait so the voice doesn't stutter word by word.
  static (String, String) _splitSpeakable(String text) {
    var cut = -1;
    for (final m in _sentenceEnd.allMatches(text)) {
      if (m.end >= 24) cut = m.end;
    }
    if (cut < 0) return ('', text);
    return (text.substring(0, cut), text.substring(cut));
  }

  /// Removes markdown/bullet symbols that TTS would read out or choke on.
  static String _speakable(String s) => s
      .replaceAll(RegExp(r'[*_#`>|]+'), ' ')
      .replaceAll(RegExp(r'^\s*[-•]\s+', multiLine: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Individual sentences (≥24 chars, short ones merged with the next).
  static List<String> _sentences(String text) {
    final out = <String>[];
    var start = 0;
    for (final m in _sentenceEnd.allMatches(text)) {
      if (m.end - start >= 24) {
        out.add(text.substring(start, m.end));
        start = m.end;
      }
    }
    if (start < text.length) out.add(text.substring(start));
    return out;
  }

  void _enqueueSpeech(String text, int gen) {
    if (gen != _speechGen) return;
    for (final sentence in _sentences(text)) {
      final t = _speakable(sentence);
      if (t.isNotEmpty) _speechQueue.add(t);
    }
    if (_speechQueue.isNotEmpty && !_speechWorkerRunning) {
      unawaited(_speechWorker(gen));
    }
  }

  Future<SpeechResult?> _synth(String text) async {
    try {
      return await tts.synthesize(text, slot: _speechSlot++ % 3);
    } catch (e) {
      log('TTS failed: $e');
      return null;
    }
  }

  /// Plays queued sentences in order, synthesizing the next one while the
  /// current one plays so there are no gaps between sentences.
  Future<void> _speechWorker(int gen) async {
    _speechWorkerRunning = true;
    try {
      SpeechResult? current;
      while (gen == _speechGen) {
        if (current == null) {
          if (_speechQueue.isEmpty) break;
          current = await _synth(_speechQueue.removeAt(0));
          continue;
        }
        if (state != AssistantState.speaking) {
          state = AssistantState.speaking;
          status = Strings.t('speaking');
          notifyListeners();
        }
        final envelope = tts.amplitudeEnvelope(
            current.samples, current.sampleRate,
            windowMs: 20);
        final spoken = current.text;
        final playing = tts.playAndWait(current,
            onStarted: () =>
                avatar.startSpeaking(envelope, text: spoken, frameMs: 20));
        SpeechResult? next;
        if (_speechQueue.isNotEmpty) next = await _synth(_speechQueue.removeAt(0));
        await playing;
        current = next;
      }
    } finally {
      _speechWorkerRunning = false;
    }
    if (gen != _speechGen) return;
    // More text may have been queued after the last check.
    if (_speechQueue.isNotEmpty) {
      unawaited(_speechWorker(gen));
      return;
    }
    _finishIfIdle(gen);
  }

  void _finishIfIdle(int gen) {
    if (gen != _speechGen ||
        _generating ||
        _speechWorkerRunning ||
        _speechQueue.isNotEmpty) {
      return;
    }
    unawaited(avatar.stopSpeaking());
    state = AssistantState.ready;
    status = Strings.t('ready');
    notifyListeners();
  }

  /// Speak [text] with TTS + avatar lip sync (the 🔊 button on replies).
  Future<void> speak(String text) async {
    if (_speechWorkerRunning) await interrupt();
    final gen = ++_speechGen;
    _enqueueSpeech(text, gen);
    _finishIfIdle(gen);
  }

  // ---- notes & tasks -------------------------------------------------------

  Future<int> saveNote(String body, {String kind = 'note', String? title}) async {
    final t = title ??
        (body.length > 50 ? '${body.substring(0, 50).trim()}…' : body.trim());
    final id = await _m.addNote(t, body, kind);
    _k.invalidate();
    bumpData();
    return id;
  }

  Future<void> updateNote(int id, String title, String body) async {
    await _m.updateNote(id, title, body);
    _k.invalidate();
    bumpData();
  }

  Future<void> deleteNote(int id) async {
    await _m.deleteNote(id);
    _k.invalidate();
    bumpData();
  }

  // ---- voice notes ---------------------------------------------------------

  Future<bool> startVoiceNote() async {
    if (!canSend) return false;
    _openingMic = true;
    error = null;
    bool ok;
    try {
      ok = await _startInput(note: true);
    } catch (e) {
      _fail('Microphone', e);
      return false;
    } finally {
      _openingMic = false;
    }
    if (!ok) {
      status = Strings.t('mic_denied');
      notifyListeners();
      return false;
    }
    recordingNote = true;
    notifyListeners();
    return true;
  }

  /// Stops recording, transcribes and saves a voice note. Returns its text.
  Future<String?> stopVoiceNote({bool automatic = false}) async {
    if (!recordingNote || taskRunning) return null;
    final epoch = _inputEpoch;
    taskRunning = true;
    status = Strings.t('transcribing');
    notifyListeners();
    bool resumed = false;
    try {
      final text = await _finishInput(automatic: automatic, note: true);
      if (epoch != _inputEpoch) return null;
      if (text == null) {
        resumed = true;
        return null;
      }
      if (text.isEmpty) return '';
      final stamp = IstTime.now();
      await saveNote(text,
          kind: 'voice',
          title: '${Strings.t('voice_note')} '
              '${stamp.day}/${stamp.month} '
              '${stamp.hour.toString().padLeft(2, '0')}:'
              '${stamp.minute.toString().padLeft(2, '0')}');
      return text;
    } catch (e) {
      if (epoch == _inputEpoch) _fail('Transcribe', e);
      return null;
    } finally {
      recordingNote = resumed;
      taskRunning = false;
      if (epoch == _inputEpoch) {
        if (state == AssistantState.ready) status = Strings.t('ready');
        notifyListeners();
      }
    }
  }

  // ---- background tasks ----------------------------------------------------

  /// Tracks [taskRunning] (pausing chat input) around a task stream.
  /// Delta streams become cumulative; pass [cumulative] when they already are.
  Stream<String> _track(Stream<String> s, {bool cumulative = false}) async* {
    taskRunning = true;
    notifyListeners();
    final b = StringBuffer();
    try {
      await for (final piece in s) {
        if (cumulative) {
          yield piece;
        } else {
          b.write(piece);
          yield b.toString();
        }
      }
    } finally {
      taskRunning = false;
      notifyListeners();
    }
  }

  Stream<String> _task(String instruction, String content,
          {int maxTokens = 512}) =>
      llm.task(
          instruction: instruction,
          content: content,
          language: _language,
          maxTokens: maxTokens);

  static const _partChars = 2500;

  /// Summarize long text map-reduce style: ≤4 parts, then combine.
  Stream<String> _summarizeLong(String text, String instruction) async* {
    if (text.length <= _partChars * 2) {
      yield* _task(instruction, text, maxTokens: 600);
      return;
    }
    final partsCount = (text.length / _partChars).ceil().clamp(2, 4);
    final step = text.length ~/ partsCount;
    final partials = <String>[];
    for (var i = 0; i < partsCount; i++) {
      final start = i * step;
      final end = (start + _partChars).clamp(0, text.length);
      yield '\u200B${Strings.t('reading_part')} ${i + 1}/$partsCount…';
      partials.add(await llm.collect(_task(
          'Summarize this part of a document in 3-5 bullet points.',
          text.substring(start, end),
          maxTokens: 300)));
    }
    yield '\u200B';
    yield* _task(instruction, partials.join('\n'), maxTokens: 600);
  }

  /// UI-facing cumulative stream. Progress messages start with U+200B.
  Stream<String> summarizeDocument(int docId) async* {
    final text = await _m.documentContent(docId);
    yield* _track(
        _progressAware(_summarizeLong(text,
            'Write a clear summary with the key points as "-" bullets.')),
        cumulative: true);
  }

  Stream<String> extractKeyInfo(int docId) async* {
    final text = await _m.documentContent(docId);
    yield* _track(
        _progressAware(_summarizeLong(
            text,
            'Extract the important information: names, dates, numbers, '
            'decisions and deadlines, as "-" bullets.')),
        cumulative: true);
  }

  static String _clip(String s, int n) => s.length > n ? s.substring(0, n) : s;

  Stream<String> askDocument(int docId, String question) async* {
    final hits = await _k.search(question, k: 4, docId: docId);
    final content = hits.isEmpty
        ? await _m.documentContent(docId)
        : KnowledgeService.formatContext(hits, maxChars: 3000);
    yield* _track(_task(
        'Answer the question using only this document text. If the answer '
        'is not in it, say so.\nQuestion: $question',
        _clip(content, 3000)));
  }

  Stream<String> compareDocuments(
      int a, int b, String nameA, String nameB) async* {
    Future<String> digest(int id) async {
      final t = await _m.documentContent(id);
      if (t.length <= 2000) return t;
      return llm.collect(_task('Summarize this document in 6-8 bullet points.',
          _clip(t, _partChars * 2),
          maxTokens: 350));
    }

    yield* _track(cumulative: true, _progressAware(() async* {
      yield '\u200B${Strings.t('reading_part')} 1/2…';
      final da = await digest(a);
      yield '\u200B${Strings.t('reading_part')} 2/2…';
      final db = await digest(b);
      yield '\u200B';
      yield* _task(
          'Compare document A and document B. List the main similarities '
          'and the main differences as "-" bullets.',
          'Document A ($nameA):\n$da\n\nDocument B ($nameB):\n$db',
          maxTokens: 600);
    }()));
  }

  /// Rewrites raw text (voice note, chat) into structured notes.
  Stream<String> notesFromText(String text) => _track(_task(
      'Turn this into clean, organized notes with a short title line and '
      '"-" bullets for the key points.',
      _clip(text, 5000),
      maxTokens: 600));

  /// Extracts action items from [text] into the tasks list.
  Future<List<String>> extractTasks(String text, {int? noteId}) async {
    taskRunning = true;
    notifyListeners();
    try {
      final out = await llm.collect(_task(
          'List every action item or task in this text, one per line, each '
          'starting with "- ". If there are none, reply exactly NONE.',
          _clip(text, 5000),
          maxTokens: 400));
      final tasks = out
          .split('\n')
          .map((l) => l.trim())
          .where((l) => RegExp(r'^([-*•]|\d+[.)])\s+').hasMatch(l))
          .map((l) => l.replaceFirst(RegExp(r'^([-*•]|\d+[.)])\s+'), '').trim())
          .where((l) => l.isNotEmpty)
          .toList();
      for (final t in tasks) {
        await _m.addTask(t, noteId: noteId);
      }
      return tasks;
    } finally {
      taskRunning = false;
      bumpData();
    }
  }

  String get conversationText => transcript
      .map((e) => '${e.role == 'user' ? 'Me' : 'Assistant'}: ${e.text}')
      .join('\n');

  /// Summary of today's chats, notes and tasks.
  Stream<String> dailySummary() async* {
    final since = IstTime.startOfToday;
    final msgs = await _m.messagesSince(since);
    final notes = await _m.listNotes(since: since);
    final tasks = await _m.listTasks();
    final b = StringBuffer();
    if (notes.isNotEmpty) {
      b.writeln('Notes today:');
      for (final n in notes.where((n) => n.kind != 'summary')) {
        b.writeln('- [${IstTime.time(n.created)}] ${n.title}: ${n.body}');
      }
    }
    if (tasks.isNotEmpty) {
      b.writeln('Tasks:');
      for (final t in tasks.take(30)) {
        b.writeln('- [${t.done ? 'done' : 'open'}] ${t.text}');
      }
    }
    if (msgs.isNotEmpty) {
      b.writeln('Conversations today:');
      for (final m in msgs.where((m) => m.role == 'user')) {
        b.writeln('- [${IstTime.time(m.ts)}] ${m.text}');
      }
    }
    final content = b.toString();
    if (content.trim().isEmpty) {
      yield Strings.t('nothing_today');
      return;
    }
    yield* _track(_task(
        'Write a short daily summary: what I worked on, key notes, open '
        'tasks and suggested next steps. Use "-" bullets.',
        _clip(content, 6000),
        maxTokens: 600));
  }

  /// Passes progress markers (U+200B prefix) through untouched and makes the
  /// final answer cumulative on its own.
  Stream<String> _progressAware(Stream<String> s) async* {
    final b = StringBuffer();
    await for (final piece in s) {
      if (piece.startsWith('\u200B')) {
        b.clear();
        if (piece.length > 1) yield piece;
      } else {
        b.write(piece);
        yield b.toString();
      }
    }
  }

  // ---- avatar --------------------------------------------------------------

  /// Loads the selected avatar into a freshly created viewer (after the
  /// models finish loading, so native work never overlaps).
  Future<void> loadAvatarInto(ThermionViewer viewer) async {
    await initDone.future;
    avatar.onLog = (m) => log('Avatar: $m');
    final path = await avatarGlbPath();
    if (path == null) {
      avatarError = Strings.t('no_avatar');
      log('Avatar: none downloaded');
      notifyListeners();
      return;
    }
    try {
      log('Avatar: loading ${path.split(Platform.pathSeparator).last}');
      await avatar.attach(viewer, path);
      avatarError = null;
      log('Avatar: attached');
    } catch (e) {
      avatarError = e.toString();
      log('Avatar attach failed: $e');
    }
    notifyListeners();
  }

  Future<String?> avatarGlbPath() async {
    final spec = await ModelManager.instance.activeSpec(ModelKind.avatar);
    if (spec == null) return null;
    return (await ModelManager.instance.payloadFile(spec)).path;
  }

  @override
  void dispose() {
    _inputEpoch++;
    _playbackSub?.cancel();
    unawaited(stt.dispose());
    unawaited(llm.unload());
    unawaited(tts.dispose());
    unawaited(avatar.dispose());
    super.dispose();
  }
}
