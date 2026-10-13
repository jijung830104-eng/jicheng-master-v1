import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/session.dart';
import 'llm.dart';
import 'settings.dart';
import 'stt.dart';

/// What the UI needs from "the brains": transcription, translation, prediction, summary.
abstract class Backend {
  String get label;

  /// Transcribes one self-contained audio chunk. Returns raw utterances (not yet translated).
  Future<List<Utterance>> transcribe(File audio, String language);

  Future<void> translate(Session session, List<Segment> segs);
  Future<Prediction> predict(Session session);
  Future<String> summarize(Session session);
}

/// Everything runs on the device: STT provider + Claude, with the user's own keys.
class DirectBackend implements Backend {
  DirectBackend(this.settings, {http.Client? client})
      : _stt = settings.stt == SttMode.openai
            ? OpenAiCompatibleStt(baseUrl: settings.sttBaseUrl, apiKey: settings.sttApiKey, model: settings.sttModel, client: client)
            : null,
        _llm = ClaudeLlm(
          apiKey: settings.anthropicApiKey,
          model: settings.llmModel,
          effortFast: settings.effortFast,
          effortDeep: settings.effortDeep,
          fallbacks: settings.fallbacks,
          client: client,
        );

  final AppSettings settings;
  final SttProvider? _stt;
  final ClaudeLlm _llm;

  @override
  String get label => 'direct (${_stt?.name ?? 'no STT'} + ${settings.llmModel})';

  @override
  Future<List<Utterance>> transcribe(File audio, String language) async {
    final stt = _stt;
    if (stt == null) throw StateError('STT가 설정되지 않았습니다 (설정에서 Whisper API를 지정하세요)');
    return stt.transcribe(audio, language);
  }

  @override
  Future<void> translate(Session session, List<Segment> segs) => _llm.translate(session, segs, settings.glossary);

  @override
  Future<Prediction> predict(Session session) => _llm.predict(session, settings.profile);

  @override
  Future<String> summarize(Session session) => _llm.summarize(session, settings.profile);
}

/// Talks to the FastAPI server in apps/lecture-translator (e.g. a PC with a
/// GPU running faster-whisper). The server keeps its own copy of the session;
/// the app mirrors segments locally and still owns the Drive upload.
class ServerBackend implements Backend {
  ServerBackend(this.settings, {http.Client? client}) : _client = client ?? http.Client();

  final AppSettings settings;
  final http.Client _client;
  final Map<String, String> _remoteIds = {};

  String get _base => settings.serverUrl.replaceAll(RegExp(r'/+$'), '');

  @override
  String get label => 'server ($_base)';

  Future<String> _remoteId(Session s) async {
    final cached = _remoteIds[s.id];
    if (cached != null) return cached;
    final r = await _client.post(Uri.parse('$_base/api/sessions'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'title': s.title, 'src_lang': s.srcLang, 'tgt_lang': s.tgtLang}));
    _check(r);
    final id = (jsonDecode(r.body) as Map<String, dynamic>)['id'] as String;
    _remoteIds[s.id] = id;
    return id;
  }

  /// The server transcribes *and* translates in one call; we return the
  /// translated segments through [translate] by stashing them here.
  final Map<String, List<Segment>> _pending = {};

  Future<List<Segment>> ingest(Session session, File audio, double? offset) async {
    final rid = await _remoteId(session);
    final req = http.MultipartRequest('POST', Uri.parse('$_base/api/sessions/$rid/chunk'))
      ..files.add(await http.MultipartFile.fromPath('file', audio.path));
    if (offset != null) req.fields['offset'] = offset.toString();
    final r = await http.Response.fromStream(await _client.send(req).timeout(const Duration(minutes: 3)));
    _check(r);
    final added = (jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>)['added'] as List;
    return added.map((e) => Segment.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<List<Utterance>> transcribe(File audio, String language) =>
      throw UnsupportedError('ServerBackend transcribes through ingest()');

  @override
  Future<void> translate(Session session, List<Segment> segs) async {
    final done = _pending.remove(session.id);
    if (done == null) return;
    final byId = {for (final s in done) s.id: s.ko};
    for (final s in segs) {
      s.ko = byId[s.id] ?? s.ko;
    }
  }

  @override
  Future<Prediction> predict(Session session) async {
    final rid = await _remoteId(session);
    final r = await _client.post(Uri.parse('$_base/api/sessions/$rid/predict'));
    _check(r);
    return Prediction.fromJson(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }

  @override
  Future<String> summarize(Session session) async {
    final rid = await _remoteId(session);
    final r = await _client.post(Uri.parse('$_base/api/sessions/$rid/summary')).timeout(const Duration(minutes: 15));
    _check(r);
    return (jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>)['summary_md'] as String;
  }

  void _check(http.Response r) {
    if (r.statusCode >= 300) throw HttpException('server ${r.statusCode}: ${r.body}');
  }
}

Backend buildBackend(AppSettings s, {http.Client? client}) =>
    s.backend == BackendMode.server ? ServerBackend(s, client: client) : DirectBackend(s, client: client);
