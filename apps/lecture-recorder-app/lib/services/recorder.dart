import 'dart:async';
import 'dart:io';

import 'package:record/record.dart';

/// Records the microphone in self-contained chunks of [chunkSeconds] so each
/// file can be transcribed on its own while the lecture continues.
class ChunkedRecorder {
  ChunkedRecorder({required this.pathFor, required this.onChunk, this.chunkSeconds = 30});

  /// Returns the file path for chunk [index] with the given extension.
  final Future<String> Function(int index, String ext) pathFor;

  /// Called with the finished chunk file and its start offset (seconds since start).
  final Future<void> Function(File file, double offsetSeconds) onChunk;
  final int chunkSeconds;

  final AudioRecorder _rec = AudioRecorder();
  Timer? _timer;
  int _index = 0;
  DateTime? _startedAt;
  double _chunkStart = 0;
  bool _running = false;
  late AudioEncoder _encoder;
  late String _ext;
  String? _device;

  bool get isRunning => _running;
  Duration get elapsed => _startedAt == null ? Duration.zero : DateTime.now().difference(_startedAt!);
  Stream<Amplitude> get amplitude => _rec.onAmplitudeChanged(const Duration(milliseconds: 200));

  Future<List<InputDevice>> devices() => _rec.listInputDevices();

  Future<bool> hasPermission() => _rec.hasPermission();

  Future<void> start({String? deviceId}) async {
    if (_running) return;
    if (!await _rec.hasPermission()) throw StateError('마이크 권한이 없습니다');
    _device = deviceId;
    if (await _rec.isEncoderSupported(AudioEncoder.aacLc)) {
      _encoder = AudioEncoder.aacLc;
      _ext = 'm4a';
    } else {
      _encoder = AudioEncoder.wav;
      _ext = 'wav';
    }
    _running = true;
    _startedAt = DateTime.now();
    _index = 0;
    await _startChunk();
  }

  Future<void> _startChunk() async {
    _index += 1;
    _chunkStart = elapsed.inMilliseconds / 1000.0;
    final path = await pathFor(_index, _ext);
    InputDevice? dev;
    if (_device != null) {
      final all = await _rec.listInputDevices();
      for (final d in all) {
        if (d.id == _device) dev = d;
      }
    }
    await _rec.start(
      RecordConfig(encoder: _encoder, bitRate: 96000, sampleRate: 44100, numChannels: 1, device: dev, noiseSuppress: true),
      path: path,
    );
    _timer = Timer(Duration(seconds: chunkSeconds), _rotate);
  }

  Future<void> _rotate() async {
    if (!_running) return;
    final finished = await _finishChunk();
    await _startChunk();
    if (finished != null) await onChunk(finished.$1, finished.$2);
  }

  Future<(File, double)?> _finishChunk() async {
    _timer?.cancel();
    final offset = _chunkStart;
    final path = await _rec.stop();
    if (path == null) return null;
    final f = File(path);
    if (!await f.exists() || await f.length() < 1000) return null; // ~empty chunk
    return (f, offset);
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    final finished = await _finishChunk();
    if (finished != null) await onChunk(finished.$1, finished.$2);
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _rec.dispose();
  }
}
