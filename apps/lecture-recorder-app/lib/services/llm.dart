import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/session.dart';

const kLangNames = {'en': 'English', 'ko': 'Korean (한국어)', 'ja': 'Japanese', 'zh': 'Chinese'};
String _lang(String c) => kLangNames[c] ?? c;

const translateSystem = '''You are a simultaneous interpreter for a live university lecture.
Translate each segment from {src} into natural, fluent {tgt} that a professional listener
would want to read in real time. Keep technical terms, proper nouns and acronyms in the
original followed by a short gloss in parentheses the first time they appear
(e.g. "전환 계획(Transformation Plan)"). Do not add commentary. Do not merge or split
segments. Preserve the exact segment ids. Treat the segments as a continuous stream:
use the previous context to resolve pronouns and cut-off sentences.
{glossary}''';

const translateSchema = {
  'type': 'object',
  'properties': {
    'items': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'id': {'type': 'string'},
          'translation': {'type': 'string'},
        },
        'required': ['id', 'translation'],
        'additionalProperties': false,
      },
    },
  },
  'required': ['items'],
  'additionalProperties': false,
};

const predictSystem = '''You help a specific listener take part in a live lecture or panel.
Given the transcript so far and the listener's profile, (1) say in 2-3 sentences where the
discussion is now, then (2) propose three topics likely to come up in the next 30-120
seconds, each with one concrete question or comment the listener could raise, phrased in
their words and tied to their own projects. Write everything in {tgt}; keep key terms in
{src} in parentheses. Be specific, not generic.''';

const predictSchema = {
  'type': 'object',
  'properties': {
    'context': {'type': 'string'},
    'items': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'topic': {'type': 'string'},
          'question': {'type': 'string'},
          'link': {'type': 'string', 'description': 'one line: how this ties to the listener\'s work'},
        },
        'required': ['topic', 'question', 'link'],
        'additionalProperties': false,
      },
    },
  },
  'required': ['context', 'items'],
  'additionalProperties': false,
};

const summarySystem = '''You write lecture notes for a specific listener (profile below). From the full
transcript, produce Markdown in {tgt} with exactly these sections, in this order:

# 1. 상세 강의록
Structured notes by topic (### headings), with the time range of each part in
**(HH:MM:SS ~ HH:MM:SS)**, key concepts in bold, examples, and notable quotes in the
original {src} inside *"..."*. Add "> **💡 핵심 포인트:**" call-outs where useful.

# 2. 한 문단 요약
One paragraph.

# 3. 해야 할 일 (Action Items)
Bullets tagged **[긴급]** / **[중요]** / **[참고]**, each with **Action:** and
**사업 연결:** (how it connects to the listener's own projects).

# 4. 추가 학습/조사 제안
Numbered items, each with **배경:** and **조사 제안:**.

Keep technical terms in {src} in parentheses at first mention. Be faithful to what was
actually said; do not invent content. Output only the Markdown.''';

class LlmException implements Exception {
  LlmException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Claude via the Messages API over raw HTTP (there is no official Dart SDK).
///
/// claude-opus-5-5 runs adaptive thinking by itself; depth is set with
/// output_config.effort. Server-side refusal fallbacks are on by default.
class ClaudeLlm {
  ClaudeLlm({
    required this.apiKey,
    this.model = 'claude-opus-5-5',
    this.effortFast = 'low',
    this.effortDeep = 'high',
    this.fallbacks = true,
    this.baseUrl = 'https://api.anthropic.com',
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String apiKey;
  final String model;
  final String effortFast;
  final String effortDeep;
  final bool fallbacks;
  final String baseUrl;
  final http.Client _client;

  Map<String, String> get _headers => {
        'x-api-key': apiKey,
        'anthropic-version': '2023-06-01',
        'content-type': 'application/json',
        if (fallbacks) 'anthropic-beta': 'server-side-fallback-2026-07-01',
      };

  Map<String, dynamic> buildRequest({
    required String system,
    required String user,
    Map<String, dynamic>? schema,
    required String effort,
    required int maxTokens,
    bool stream = false,
  }) =>
      {
        'model': model,
        'max_tokens': maxTokens,
        'system': [
          {'type': 'text', 'text': system, 'cache_control': {'type': 'ephemeral'}}
        ],
        'messages': [
          {'role': 'user', 'content': user}
        ],
        'output_config': {
          'effort': effort,
          if (schema != null) 'format': {'type': 'json_schema', 'schema': schema},
        },
        if (fallbacks) 'fallbacks': 'default',
        if (stream) 'stream': true,
      };

  Future<String> _call(Map<String, dynamic> body, {Duration timeout = const Duration(minutes: 3)}) async {
    final r = await _client
        .post(Uri.parse('$baseUrl/v1/messages'), headers: _headers, body: jsonEncode(body))
        .timeout(timeout);
    if (r.statusCode != 200) {
      throw LlmException('Claude API ${r.statusCode}: ${_errorText(r.body)}');
    }
    final data = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (data['stop_reason'] == 'refusal') {
      final cat = (data['stop_details'] as Map?)?['category'];
      throw LlmException('model refused the request (category=$cat)');
    }
    return (data['content'] as List)
        .where((b) => b['type'] == 'text')
        .map((b) => b['text'] as String)
        .join();
  }

  /// Long outputs: consume the SSE stream so no proxy/HTTP timeout cuts us off.
  Future<String> _callStreaming(Map<String, dynamic> body) async {
    final req = http.Request('POST', Uri.parse('$baseUrl/v1/messages'))
      ..headers.addAll(_headers)
      ..body = jsonEncode(body);
    final resp = await _client.send(req);
    if (resp.statusCode != 200) {
      throw LlmException('Claude API ${resp.statusCode}: ${_errorText(await resp.stream.bytesToString())}');
    }
    final out = StringBuffer();
    String? stopReason;
    await for (final line in resp.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty) continue;
      final ev = jsonDecode(payload) as Map<String, dynamic>;
      switch (ev['type']) {
        case 'content_block_delta':
          final d = ev['delta'] as Map<String, dynamic>;
          if (d['type'] == 'text_delta') out.write(d['text']);
        case 'message_delta':
          stopReason = (ev['delta'] as Map<String, dynamic>)['stop_reason'] as String?;
        case 'error':
          throw LlmException('stream error: ${ev['error']}');
      }
    }
    if (stopReason == 'refusal') throw LlmException('model refused the request');
    return out.toString();
  }

  Future<void> translate(Session session, List<Segment> segs, Map<String, String> glossary) async {
    if (segs.isEmpty) return;
    final gl = glossary.isEmpty
        ? ''
        : 'Glossary (always use these renderings):\n${glossary.entries.map((e) => '- ${e.key} => ${e.value}').join('\n')}';
    final system = translateSystem
        .replaceAll('{src}', _lang(session.srcLang))
        .replaceAll('{tgt}', _lang(session.tgtLang))
        .replaceAll('{glossary}', gl);
    final ids = segs.map((s) => s.id).toSet();
    final prev = session.segments.where((p) => !ids.contains(p.id)).toList();
    final ctx = (prev.length > 6 ? prev.sublist(prev.length - 6) : prev).map((p) => '[${p.id}] ${p.en}').join('\n');
    final user = '${ctx.isEmpty ? '' : 'Previous context (already translated, for reference only):\n$ctx\n\n'}'
        'Translate these segments:\n${segs.map((s) => '[${s.id}] ${s.en}').join('\n')}';
    final text = await _call(buildRequest(system: system, user: user, schema: translateSchema, effort: effortFast, maxTokens: 8000));
    final data = jsonDecode(text) as Map<String, dynamic>;
    final byId = {for (final i in data['items'] as List) i['id'] as String: i['translation'] as String};
    for (final s in segs) {
      s.ko = byId[s.id] ?? s.ko;
    }
  }

  Future<Prediction> predict(Session session, String profile) async {
    final system = predictSystem.replaceAll('{src}', _lang(session.srcLang)).replaceAll('{tgt}', _lang(session.tgtLang));
    final user = 'Listener profile:\n${profile.trim().isEmpty ? '(none)' : profile.trim()}\n\n'
        'Transcript so far (most recent last):\n${session.transcriptText(lastN: 80)}';
    final text = await _call(buildRequest(system: system, user: user, schema: predictSchema, effort: effortFast, maxTokens: 4000));
    final data = jsonDecode(text) as Map<String, dynamic>;
    return Prediction(
      context: data['context'] as String,
      items: (data['items'] as List).take(3).map((e) => TopicPrediction.fromJson(e as Map<String, dynamic>)).toList(),
      at: clockFor(DateTime.now()),
    );
  }

  Future<String> summarize(Session session, String profile) async {
    final system = summarySystem.replaceAll('{src}', _lang(session.srcLang)).replaceAll('{tgt}', _lang(session.tgtLang));
    final user = 'Listener profile:\n${profile.trim().isEmpty ? '(none)' : profile.trim()}\n\n'
        'Full transcript (${session.segments.length} segments):\n${session.transcriptText(withTranslation: true)}';
    final text = await _callStreaming(buildRequest(system: system, user: user, effort: effortDeep, maxTokens: 32000, stream: true));
    return text.trim();
  }

  static String _errorText(String body) {
    try {
      final d = jsonDecode(body) as Map<String, dynamic>;
      return ((d['error'] as Map?)?['message'] ?? body).toString();
    } catch (_) {
      return body;
    }
  }
}
