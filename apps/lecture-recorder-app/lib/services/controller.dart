import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/session.dart';
import 'backend.dart';
import 'drive_sync.dart';
import 'recorder.dart';
import 'settings.dart';
import 'storage.dart';

/// Drives one session: recording -> chunk queue -> STT -> translation -> save,
/// plus prediction, summary and Drive upload. UI listens via ChangeNotifier.
class SessionController extends ChangeNotifier {
  SessionController({required this.session, required this.settings, required this.store, required this.backend, this.drive});

  final Session session;
  final AppSettings settings;
  final LocalStore store;
  final Backend backend;
  final DriveSync? drive;

  ChunkedRecorder? _recorder;
  Timer? _predictTimer;
  Future<void> _queue = Future.value();
  int _pendingChunks = 0;

  String status = '대기';
  String? error;
  bool busyPredict = false;
  bool busySummary = false;
  bool busyUpload = false;
  String? inputDeviceId;

  bool get isRecording => _recorder?.isRunning ?? false;
  int get pendingChunks => _pendingChunks;
  Duration get elapsed => _recorder?.elapsed ?? Duration.zero;
  Stream<double>? get amplitude => _recorder?.amplitude.map((a) => a.current);

  void _set({String? status, String? error}) {
    if (status != null) this.status = status;
    this.error = error;
    notifyListeners();
  }

  // ----- recording ------------------------------------------------------------
  Future<void> startRecording() async {
    if (isRecording) return;
    final rec = ChunkedRecorder(
      chunkSeconds: settings.chunkSeconds,
      pathFor: (i, ext) async => (await store.audioFile(session.id, i, ext)).path,
      onChunk: _enqueueChunk,
    );
    await rec.start(deviceId: inputDeviceId);
    _recorder = rec;
    if (settings.autoPredictMinutes > 0) {
      _predictTimer = Timer.periodic(Duration(minutes: settings.autoPredictMinutes), (_) => predict());
    }
    _set(status: '녹음 중');
  }

  Future<void> stopRecording() async {
    _predictTimer?.cancel();
    final rec = _recorder;
    if (rec == null) return;
    _set(status: '마지막 청크 처리 중');
    await rec.stop();
    await rec.dispose();
    _recorder = null;
    await _queue;
    _set(status: '정지됨');
  }

  Future<void> _enqueueChunk(File file, double offset) {
    _pendingChunks += 1;
    notifyListeners();
    _queue = _queue.then((_) => _processChunk(file, offset)).catchError((Object e) {
      _set(error: '청크 처리 실패: $e');
    }).whenComplete(() {
      _pendingChunks -= 1;
      notifyListeners();
    });
    return _queue;
  }

  Future<void> _processChunk(File file, double offset) async {
    session.chunkCount += 1;
    await store.save(session);
    final b = backend;
    List<Segment> added;
    if (b is ServerBackend) {
      final segs = await b.ingest(session, file, offset);
      added = [];
      for (final s in segs) {
        final local = session.addSegment(s.en, start: s.start, end: s.end);
        local.ko = s.ko;
        added.add(local);
      }
    } else {
      final utts = await b.transcribe(file, session.srcLang);
      added = [
        for (final u in utts)
          if (u.text.trim().isNotEmpty)
            session.addSegment(u.text,
                start: u.start == null ? null : offset + u.start!, end: u.end == null ? null : offset + u.end!),
      ];
      if (added.isNotEmpty) {
        await store.save(session);
        notifyListeners();
        try {
          await b.translate(session, added);
        } catch (e) {
          for (final s in added) {
            if (s.ko.isEmpty) s.ko = '(번역 실패: $e)';
          }
        }
      }
    }
    await store.save(session);
    if (error != null && error!.startsWith('청크')) error = null;
    notifyListeners();
  }

  /// Text that was transcribed elsewhere (manual entry).
  Future<void> addText(String text) async {
    if (text.trim().isEmpty) return;
    final seg = session.addSegment(text);
    await store.save(session);
    notifyListeners();
    try {
      await backend.translate(session, [seg]);
    } catch (e) {
      seg.ko = '(번역 실패: $e)';
    }
    await store.save(session);
    notifyListeners();
  }

  // ----- analysis -------------------------------------------------------------
  Future<void> predict() async {
    if (busyPredict || session.segments.isEmpty) return;
    busyPredict = true;
    notifyListeners();
    try {
      session.prediction = await backend.predict(session);
      await store.save(session);
      _set();
    } catch (e) {
      _set(error: '토픽 예측 실패: $e');
    } finally {
      busyPredict = false;
      notifyListeners();
    }
  }

  Future<void> summarize() async {
    if (busySummary || session.segments.isEmpty) return;
    busySummary = true;
    _set(status: '요약 생성 중');
    try {
      await _queue;
      session.summaryMd = await backend.summarize(session);
      await store.save(session);
      await store.export(session);
      _set(status: '요약 완료');
      if (settings.driveEnabled && drive != null) await uploadToDrive();
    } catch (e) {
      _set(error: '요약 실패: $e');
    } finally {
      busySummary = false;
      notifyListeners();
    }
  }

  Future<void> uploadToDrive() async {
    final d = drive;
    if (d == null || busyUpload) return;
    busyUpload = true;
    _set(status: 'Drive 업로드 중');
    try {
      if (!d.isSignedIn) await d.signIn();
      await d.upload(session, onProgress: (m) => _set(status: 'Drive: $m'));
      await store.save(session);
      _set(status: 'Drive 업로드 완료');
    } catch (e) {
      _set(error: 'Drive 업로드 실패: $e');
    } finally {
      busyUpload = false;
      notifyListeners();
    }
  }

  Future<void> rename(String title) async {
    session.title = title;
    await store.save(session);
    notifyListeners();
  }

  @override
  void dispose() {
    _predictTimer?.cancel();
    _recorder?.dispose();
    super.dispose();
  }
}
