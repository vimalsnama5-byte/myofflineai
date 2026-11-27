import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/model_catalog.dart';
import 'download_service.dart';
import 'model_manager.dart';

/// App-wide download + selection state for the model pages. Lives outside
/// any screen so a download keeps running (and its progress stays visible)
/// while the user moves between the Brain / Ear / Speech / Avatar lists.
class ModelDownloads extends ChangeNotifier {
  ModelDownloads._();
  static final ModelDownloads instance = ModelDownloads._();

  final _service = DownloadService();
  final Map<String, StreamSubscription<DownloadProgress>> _subs = {};

  /// spec id → latest progress, while downloading.
  final Map<String, DownloadProgress> progress = {};

  /// spec id → last error message.
  final Map<String, String> errors = {};

  /// spec id → downloaded and complete.
  final Map<String, bool> installed = {};

  /// Selected spec id per kind (may point at a model not downloaded).
  Map<ModelKind, String> selection = {};

  bool isDownloading(String id) => _subs.containsKey(id);
  bool isInstalled(String id) => installed[id] == true;

  /// The selected model if it is downloaded, else null.
  String? activeId(ModelKind kind) {
    final id = selection[kind];
    return id != null && isInstalled(id) ? id : null;
  }

  int installedCount(ModelKind kind) =>
      specsFor(kind).where((s) => isInstalled(s.id)).length;

  Future<void> refresh() async {
    final mm = ModelManager.instance;
    selection = await mm.selection();
    for (final kind in ModelKind.values) {
      for (final spec in specsFor(kind)) {
        installed[spec.id] = await mm.isInstalled(spec);
      }
    }
    installed[kCustomAvatarSpec.id] = await (await mm.payloadFile(
      kCustomAvatarSpec,
    )).exists();
    notifyListeners();
  }

  void start(ModelSpec spec) {
    if (isDownloading(spec.id)) return;
    errors.remove(spec.id);
    progress[spec.id] = const DownloadProgress(0, 'Starting…');
    notifyListeners();
    _subs[spec.id] = _service
        .download(spec)
        .listen(
          (p) {
            progress[spec.id] = p;
            notifyListeners();
          },
          onError: (Object e) {
            _subs.remove(spec.id)?.cancel();
            progress.remove(spec.id);
            errors[spec.id] = '$e';
            notifyListeners();
          },
          onDone: () async {
            _subs.remove(spec.id);
            progress.remove(spec.id);
            await refresh();
            // First model of its kind becomes the active one automatically.
            if (activeId(spec.kind) == null && isInstalled(spec.id)) {
              await select(spec.kind, spec.id);
            }
          },
        );
  }

  Future<void> cancel(String id) async {
    await _subs.remove(id)?.cancel();
    progress.remove(id);
    notifyListeners();
  }

  Future<void> select(ModelKind kind, String id) async {
    await ModelManager.instance.select(kind, id);
    await refresh();
  }

  Future<void> delete(ModelSpec spec) async {
    await ModelManager.instance.delete(spec);
    await refresh();
  }
}
