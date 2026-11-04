/// Definitions for the downloadable offline model files.
///
/// Each [ModelSpec] is a set of plain files downloaded into its install
/// directory — no archive extraction on-device (avoids big memory spikes).
/// [ModelSpec.hfRepo]/[hfIncludePrefix] additionally pull every file under
/// a prefix from a HuggingFace repo listing at download time.
library;

enum ModelKind { llm, stt, tts, avatar }

class ModelFileItem {
  final String url;
  final String relPath;
  const ModelFileItem(this.url, this.relPath);
}

class ModelSpec {
  final ModelKind kind;
  final String id;
  final String name;
  final String description;

  /// Display-only size estimate.
  final int sizeBytes;

  /// Primary payload file name (LLM .gguf / avatar .glb), '' if not used.
  final String fileName;

  /// Explicit files to download.
  final List<ModelFileItem> files;

  /// Optional HuggingFace repo ('org/name') whose sibling list is fetched at
  /// download time; only files under [hfIncludePrefix] are downloaded.
  final String? hfRepo;
  final String? hfIncludePrefix;

  /// ISO 639-1 language this model serves (TTS voices / Indic STT).
  /// Matched against the assistant language so a compatible voice can
  /// be auto-selected on language changes.
  final String? lang;

  const ModelSpec({
    required this.kind,
    required this.id,
    required this.name,
    required this.description,
    required this.sizeBytes,
    this.fileName = '',
    this.files = const [],
    this.hfRepo,
    this.hfIncludePrefix,
    this.lang,
  });

  String get sizeLabel {
    if (sizeBytes >= 1 << 30) {
      return '${(sizeBytes / (1 << 30)).toStringAsFixed(1)} GB';
    }
    if (sizeBytes < 1 << 20) return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    return '${(sizeBytes / (1 << 20)).toStringAsFixed(0)} MB';
  }
}

const _hf = 'https://huggingface.co';

const kLlmModels = <ModelSpec>[
  ModelSpec(
    kind: ModelKind.llm,
    id: 'qwen25-0.5b-q4km',
    name: 'Qwen2.5 0.5B Instruct',
    description: 'Fastest. Good on low-RAM phones.',
    sizeBytes: 397000000,
    fileName: 'qwen25-0.5b-instruct-q4km.gguf',
    files: [
      ModelFileItem(
        '$_hf/bartowski/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf',
        'qwen25-0.5b-instruct-q4km.gguf',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.llm,
    id: 'llama32-1b-q4km',
    name: 'Llama 3.2 1B Instruct',
    description: 'Smarter replies, needs ~2 GB free RAM.',
    sizeBytes: 808000000,
    fileName: 'llama32-1b-instruct-q4km.gguf',
    files: [
      ModelFileItem(
        '$_hf/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf',
        'llama32-1b-instruct-q4km.gguf',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.llm,
    id: 'smollm2-360m-q8',
    name: 'SmolLM2 360M Instruct',
    description: 'Smallest and fastest, simplest answers.',
    sizeBytes: 386000000,
    fileName: 'smollm2-360m-instruct-q8.gguf',
    files: [
      ModelFileItem(
        '$_hf/bartowski/SmolLM2-360M-Instruct-GGUF/resolve/main/SmolLM2-360M-Instruct-Q8_0.gguf',
        'smollm2-360m-instruct-q8.gguf',
      ),
    ],
  ),
];

/// AI4Bharat IndicConformer (NeMo CTC, int8) — one per-language model in
/// parismitaglobalsolutions/indicconformer-sherpa-onnx, sharing a root
/// tokens.txt. Far better Indic recognition than whisper-tiny.
ModelSpec _indicStt(String code, String label) => ModelSpec(
      kind: ModelKind.stt,
      id: 'indic-$code',
      name: 'IndicConformer $label',
      description: 'AI4Bharat — best accuracy for $label speech.',
      sizeBytes: 198000000,
      lang: code,
      files: [
        ModelFileItem(
          '$_hf/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/$code/model.int8.onnx',
          'model.int8.onnx',
        ),
        ModelFileItem(
          '$_hf/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/tokens.txt',
          'tokens.txt',
        ),
      ],
    );

// Not const: IndicConformer entries are built by _indicStt().
final kSttModels = <ModelSpec>[
  ModelSpec(
    kind: ModelKind.stt,
    id: 'whisper-tiny-en',
    name: 'Whisper Tiny (English)',
    description: 'English only — fastest.',
    sizeBytes: 110000000,
    files: [
      ModelFileItem(
        '$_hf/csukuangfj/sherpa-onnx-whisper-tiny.en/resolve/main/tiny.en-encoder.int8.onnx',
        'tiny.en-encoder.int8.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/sherpa-onnx-whisper-tiny.en/resolve/main/tiny.en-decoder.int8.onnx',
        'tiny.en-decoder.int8.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/sherpa-onnx-whisper-tiny.en/resolve/main/tiny.en-tokens.txt',
        'tiny.en-tokens.txt',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.stt,
    id: 'whisper-tiny-multi',
    name: 'Whisper Tiny (Multilingual)',
    description: 'Understands Tamil, English and 90+ languages.',
    sizeBytes: 110000000,
    files: [
      ModelFileItem(
        '$_hf/csukuangfj/sherpa-onnx-whisper-tiny/resolve/main/tiny-encoder.int8.onnx',
        'tiny-encoder.int8.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/sherpa-onnx-whisper-tiny/resolve/main/tiny-decoder.int8.onnx',
        'tiny-decoder.int8.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/sherpa-onnx-whisper-tiny/resolve/main/tiny-tokens.txt',
        'tiny-tokens.txt',
      ),
    ],
  ),
  for (final e in [
    ('ta', 'தமிழ்'),
    ('hi', 'हिन्दी'),
    ('ml', 'മലയാളം'),
    ('te', 'తెలుగు'),
    ('kn', 'ಕನ್ನಡ'),
    ('bn', 'বাংলা'),
    ('mr', 'मराठी'),
    ('ur', 'اردو'),
  ])
    _indicStt(e.$1, e.$2),
];

// Not const: rhasspy entries are built by _rhasspyVoice().
final kTtsModels = <ModelSpec>[
  ModelSpec(
    kind: ModelKind.tts,
    id: 'piper-lessac-low',
    name: 'Piper en_US Lessac',
    description: 'sherpa-onnx VITS voice, US English.',
    sizeBytes: 65000000,
    lang: 'en',
    files: [
      ModelFileItem(
        '$_hf/csukuangfj/vits-piper-en_US-lessac-low/resolve/main/en_US-lessac-low.onnx',
        'en_US-lessac-low.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/vits-piper-en_US-lessac-low/resolve/main/en_US-lessac-low.onnx.json',
        'en_US-lessac-low.onnx.json',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/vits-piper-en_US-lessac-low/resolve/main/tokens.txt',
        'tokens.txt',
      ),
    ],
    hfRepo: 'csukuangfj/vits-piper-en_US-lessac-low',
    hfIncludePrefix: 'espeak-ng-data/',
  ),
  ModelSpec(
    kind: ModelKind.tts,
    id: 'piper-ta-rasa-female',
    name: 'Piper தமிழ் Rasa (female)',
    description: 'Tamil voice. tokens.txt is generated at install.',
    sizeBytes: 110000000,
    lang: 'ta',
    files: [
      ModelFileItem(
        '$_hf/tinisoft/piper-ta_IN-rasa_female-medium/resolve/main/ta_IN-rasa_female-medium.onnx',
        'ta_IN-rasa_female-medium.onnx',
      ),
      ModelFileItem(
        '$_hf/tinisoft/piper-ta_IN-rasa_female-medium/resolve/main/ta_IN-rasa_female-medium.onnx.json',
        'ta_IN-rasa_female-medium.onnx.json',
      ),
    ],
    // espeak-ng-data is shared across Piper voices — reuse the same mirror.
    hfRepo: 'csukuangfj/vits-piper-en_US-lessac-low',
    hfIncludePrefix: 'espeak-ng-data/',
  ),
  ModelSpec(
    kind: ModelKind.tts,
    id: 'piper-ta-rasa-male',
    name: 'Piper தமிழ் Rasa (male)',
    description: 'Tamil voice. tokens.txt is generated at install.',
    sizeBytes: 110000000,
    lang: 'ta',
    files: [
      ModelFileItem(
        '$_hf/tinisoft/piper-ta_IN-rasa_male-medium/resolve/main/ta_IN-rasa_male-medium.onnx',
        'ta_IN-rasa_male-medium.onnx',
      ),
      ModelFileItem(
        '$_hf/tinisoft/piper-ta_IN-rasa_male-medium/resolve/main/ta_IN-rasa_male-medium.onnx.json',
        'ta_IN-rasa_male-medium.onnx.json',
      ),
    ],
    hfRepo: 'csukuangfj/vits-piper-en_US-lessac-low',
    hfIncludePrefix: 'espeak-ng-data/',
  ),
  // One voice per additional supported language. All are official
  // rhasspy/piper-voices files unless noted; every entry was URL-verified.
  // tokens.txt is generated at install from each model's phoneme_id_map,
  // and espeak-ng-data comes from the shared sherpa mirror (its bundle
  // contains every language dictionary these voices need).
  _rhasspyVoice(
    id: 'piper-hi-pratham',
    name: 'Piper हिन्दी Pratham',
    lang: 'hi',
    path: 'hi/hi_IN/pratham/medium/hi_IN-pratham-medium',
    sizeBytes: 63516050,
  ),
  _rhasspyVoice(
    id: 'piper-ml-arjun',
    name: 'Piper മലയാളം Arjun',
    lang: 'ml',
    path: 'ml/ml_IN/arjun/medium/ml_IN-arjun-medium',
    sizeBytes: 62950044,
  ),
  // Urdu is not in rhasspy/piper-voices — this is the sherpa maintainer's
  // own mirror, which ships its own tokens.txt + espeak-ng-data.
  ModelSpec(
    kind: ModelKind.tts,
    id: 'piper-ur-fasih',
    name: 'Piper اردو Fasih',
    description: 'Urdu voice.',
    sizeBytes: 63532169,
    lang: 'ur',
    files: [
      ModelFileItem(
        '$_hf/csukuangfj2/vits-piper-ur_PK-fasih-medium/resolve/main/ur_PK-fasih-medium.onnx',
        'ur_PK-fasih-medium.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj2/vits-piper-ur_PK-fasih-medium/resolve/main/ur_PK-fasih-medium.onnx.json',
        'ur_PK-fasih-medium.onnx.json',
      ),
      ModelFileItem(
        '$_hf/csukuangfj2/vits-piper-ur_PK-fasih-medium/resolve/main/tokens.txt',
        'tokens.txt',
      ),
    ],
    hfRepo: 'csukuangfj2/vits-piper-ur_PK-fasih-medium',
    hfIncludePrefix: 'espeak-ng-data/',
  ),
  _rhasspyVoice(
    id: 'piper-ar-kareem',
    name: 'Piper العربية Kareem',
    lang: 'ar',
    path: 'ar/ar_JO/kareem/medium/ar_JO-kareem-medium',
    sizeBytes: 63201294,
  ),
  _rhasspyVoice(
    id: 'piper-zh-huayan',
    name: 'Piper 中文 Huayan',
    lang: 'zh',
    path: 'zh/zh_CN/huayan/medium/zh_CN-huayan-medium',
    sizeBytes: 63201294,
  ),
  _rhasspyVoice(
    id: 'piper-es-ald',
    name: 'Piper Español Ald',
    lang: 'es',
    path: 'es/es_MX/ald/medium/es_MX-ald-medium',
    sizeBytes: 63201294,
  ),
  _rhasspyVoice(
    id: 'piper-fr-siwis',
    name: 'Piper Français Siwis',
    lang: 'fr',
    path: 'fr/fr_FR/siwis/medium/fr_FR-siwis-medium',
    sizeBytes: 63201294,
  ),
  _rhasspyVoice(
    id: 'piper-de-thorsten',
    name: 'Piper Deutsch Thorsten',
    lang: 'de',
    path: 'de/de_DE/thorsten/medium/de_DE-thorsten-medium',
    sizeBytes: 63201294,
  ),
  _rhasspyVoice(
    id: 'piper-pt-faber',
    name: 'Piper Português Faber',
    lang: 'pt',
    path: 'pt/pt_BR/faber/medium/pt_BR-faber-medium',
    sizeBytes: 63201294,
  ),
  _rhasspyVoice(
    id: 'piper-ru-irina',
    name: 'Piper Русский Irina',
    lang: 'ru',
    path: 'ru/ru_RU/irina/medium/ru_RU-irina-medium',
    sizeBytes: 63201294,
  ),
  // Indonesian mirror by the sherpa maintainer (ships own tokens.txt).
  ModelSpec(
    kind: ModelKind.tts,
    id: 'piper-id-news',
    name: 'Piper Indonesia News',
    description: 'Indonesian voice.',
    sizeBytes: 62946438,
    lang: 'id',
    files: [
      ModelFileItem(
        '$_hf/csukuangfj/vits-piper-id_ID-news_tts-medium/resolve/main/id_ID-news_tts-medium.onnx',
        'id_ID-news_tts-medium.onnx',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/vits-piper-id_ID-news_tts-medium/resolve/main/id_ID-news_tts-medium.onnx.json',
        'id_ID-news_tts-medium.onnx.json',
      ),
      ModelFileItem(
        '$_hf/csukuangfj/vits-piper-id_ID-news_tts-medium/resolve/main/tokens.txt',
        'tokens.txt',
      ),
    ],
    hfRepo: 'csukuangfj/vits-piper-id_ID-news_tts-medium',
    hfIncludePrefix: 'espeak-ng-data/',
  ),
];

/// Official rhasspy/piper-voices entry: `<path>.onnx` + `.onnx.json`
/// (tokens.txt generated at install; espeak-ng-data via shared mirror).
ModelSpec _rhasspyVoice({
  required String id,
  required String name,
  required String lang,
  required String path,
  required int sizeBytes,
}) {
  final base = path.split('/').last;
  return ModelSpec(
    kind: ModelKind.tts,
    id: id,
    name: name,
    description: 'Piper voice. tokens.txt is generated at install.',
    sizeBytes: sizeBytes,
    lang: lang,
    files: [
      ModelFileItem(
        '$_hf/rhasspy/piper-voices/resolve/v1.0.0/$path.onnx',
        '$base.onnx',
      ),
      ModelFileItem(
        '$_hf/rhasspy/piper-voices/resolve/v1.0.0/$path.onnx.json',
        '$base.onnx.json',
      ),
    ],
    hfRepo: 'csukuangfj/vits-piper-en_US-lessac-low',
    hfIncludePrefix: 'espeak-ng-data/',
  );
}

const kAvatarModels = <ModelSpec>[
  // Realistic MakeHuman/MPFB character from the TalkingHead project
  // (CC0 — public domain). Ships the full ARKit + Oculus viseme set
  // (viseme_aa/E/I/O/U/PP, jawOpen, eyeBlink…) on face, teeth and tongue,
  // so it gets the most accurate lip sync. Pinned to a commit.
  ModelSpec(
    kind: ModelKind.avatar,
    id: 'maya',
    name: 'Maya — realistic human (best lip sync)',
    description:
        'Realistic woman with full viseme mouth shapes, blinking and '
        'head movement. CC0 / free to use.',
    sizeBytes: 36815920,
    fileName: 'maya.glb',
    files: [
      ModelFileItem(
        'https://raw.githubusercontent.com/met4citizen/TalkingHead/8c3fe13df098fac1ad62bb61972a404d2827ba54/avatars/mpfb.glb',
        'maya.glb',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.avatar,
    id: 'facecap',
    name: 'Avatar head (lip sync)',
    description: 'Head model with ARKit blend shapes — real lip sync.',
    sizeBytes: 340000,
    fileName: 'facecap.glb',
    files: [
      ModelFileItem(
        'https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/gltf/facecap.glb',
        'facecap.glb',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.avatar,
    id: 'robot',
    name: 'Robot (full body)',
    description: 'Animated robot body, simpler mouth sync.',
    sizeBytes: 4500000,
    fileName: 'robot.glb',
    files: [
      ModelFileItem(
        'https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/gltf/RobotExpressive/RobotExpressive.glb',
        'robot.glb',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.avatar,
    id: 'xbot',
    name: 'Xbot (humanoid)',
    description: 'Animated humanoid, no face — nods while speaking.',
    sizeBytes: 7500000,
    fileName: 'xbot.glb',
    files: [
      ModelFileItem(
        'https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/gltf/Xbot.glb',
        'xbot.glb',
      ),
    ],
  ),
  ModelSpec(
    kind: ModelKind.avatar,
    id: 'vrm-sample',
    name: 'VRM girl (lip sync)',
    description: 'Anime humanoid with mouth shapes + blinking (pixiv sample, free to use).',
    sizeBytes: 10776032,
    fileName: 'vrm_sample.vrm',
    files: [
      ModelFileItem(
        'https://raw.githubusercontent.com/pixiv/three-vrm/dev/packages/three-vrm/examples/models/VRM1_Constraint_Twist_Sample.vrm',
        'vrm_sample.vrm',
      ),
    ],
  ),
];

/// Pseudo-spec for a user-imported .glb file (not downloadable).
const kCustomAvatarSpec = ModelSpec(
  kind: ModelKind.avatar,
  id: 'custom',
  name: 'Custom GLB',
  description: 'Your own .glb avatar file.',
  sizeBytes: 0,
  fileName: 'avatar.glb',
);

List<ModelSpec> specsFor(ModelKind kind) => switch (kind) {
      ModelKind.llm => kLlmModels,
      ModelKind.stt => kSttModels,
      ModelKind.tts => kTtsModels,
      ModelKind.avatar => kAvatarModels,
    };

ModelSpec specById(ModelKind kind, String id) =>
    specsFor(kind).firstWhere((s) => s.id == id,
        orElse: () => specsFor(kind).first);
