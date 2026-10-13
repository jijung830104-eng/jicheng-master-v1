import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lecture_recorder/models/session.dart';
import 'package:lecture_recorder/pages/settings_page.dart';
import 'package:lecture_recorder/services/backend.dart';
import 'package:lecture_recorder/services/llm.dart';
import 'package:lecture_recorder/services/settings.dart';
import 'package:lecture_recorder/services/stt.dart';

void main() {
  group('ClaudeLlm', () {
    test('translate builds a correct Messages API request and applies translations', () async {
      late http.Request seen;
      final client = MockClient((req) async {
        seen = req;
        final text = jsonEncode({'items': [{'id': 's2', 'translation': '안녕하세요'}]});
        return http.Response(jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': text}]}), 200,
            headers: {'content-type': 'application/json'});
      });
      final llm = ClaudeLlm(apiKey: 'k', client: client);
      final s = Session.create();
      s.addSegment('earlier');
      final seg = s.addSegment('Hello');
      await llm.translate(s, [seg], {'EMR': 'EMR(전자의무기록)'});
      expect(seg.ko, '안녕하세요');
      expect(seen.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(seen.headers['x-api-key'], 'k');
      expect(seen.headers['anthropic-beta'], 'server-side-fallback-2026-07-01');
      final body = jsonDecode(seen.body) as Map<String, dynamic>;
      expect(body['model'], 'claude-opus-5-5');
      expect(body['fallbacks'], 'default');
      expect(body.containsKey('thinking'), isFalse);
      expect(body['output_config']['effort'], 'low');
      expect(body['output_config']['format']['type'], 'json_schema');
      expect(body['system'][0]['cache_control'], {'type': 'ephemeral'});
      expect(body['system'][0]['text'], contains('EMR(전자의무기록)'));
      final user = body['messages'][0]['content'] as String;
      expect(user, contains('Previous context'));
      expect(user, contains('[s1] earlier'));
      expect(user, contains('[s2] Hello'));
    });

    test('refusal and HTTP errors surface as LlmException', () async {
      final refusing = ClaudeLlm(
          apiKey: 'k',
          client: MockClient((_) async => http.Response(
              jsonEncode({'stop_reason': 'refusal', 'stop_details': {'category': 'cyber'}, 'content': []}), 200)));
      final s = Session.create()..addSegment('x');
      expect(() => refusing.predict(s, ''), throwsA(isA<LlmException>().having((e) => e.message, 'msg', contains('cyber'))));
      final failing = ClaudeLlm(
          apiKey: 'k',
          fallbacks: false,
          client: MockClient((_) async => http.Response(jsonEncode({'error': {'message': 'bad key'}}), 401)));
      expect(() => failing.predict(s, ''), throwsA(isA<LlmException>().having((e) => e.message, 'msg', contains('401: bad key'))));
    });

    test('summarize consumes the SSE stream', () async {
      final events = [
        'event: message_start',
        'data: {"type":"message_start"}',
        '',
        'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"# 1. 상세 강의록\\n"}}',
        'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"내용"}}',
        'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}',
        'data: {"type":"message_stop"}',
      ].join('\n');
      late http.BaseRequest seen;
      final client = MockClient.streaming((req, bodyStream) async {
        seen = req;
        return http.StreamedResponse(Stream.value(utf8.encode(events)), 200);
      });
      final llm = ClaudeLlm(apiKey: 'k', client: client);
      final s = Session.create()..addSegment('x');
      final md = await llm.summarize(s, 'profile');
      expect(md, '# 1. 상세 강의록\n내용');
      expect(seen.method, 'POST');
    });
  });

  test('OpenAiCompatibleStt posts multipart and parses verbose_json segments', () async {
    final tmp = await Directory.systemTemp.createTemp('stt');
    final audio = File('${tmp.path}/c.m4a')..writeAsBytesSync([1, 2, 3]);
    late http.BaseRequest seen;
    final client = MockClient.streaming((req, body) async {
      seen = req;
      final out = jsonEncode({'text': 'a', 'segments': [{'text': ' Hello there. ', 'start': 0.0, 'end': 1.2}, {'text': ' ', 'start': 1.2, 'end': 1.3}]});
      return http.StreamedResponse(Stream.value(utf8.encode(out)), 200);
    });
    final stt = OpenAiCompatibleStt(baseUrl: 'http://x/v1/', apiKey: 'sk', client: client);
    final utts = await stt.transcribe(audio, 'en');
    expect(utts.map((u) => u.text), ['Hello there.']);
    expect(utts.single.end, 1.2);
    expect(seen.url.toString(), 'http://x/v1/audio/transcriptions');
    expect(seen.headers['Authorization'], 'Bearer sk');
    expect(seen, isA<http.MultipartRequest>());
    final mp = seen as http.MultipartRequest;
    expect(mp.fields['model'], 'whisper-1');
    expect(mp.fields['response_format'], 'verbose_json');
    expect(mp.files.single.field, 'file');
    await tmp.delete(recursive: true);
  });

  test('ServerBackend creates a remote session and ingests chunks', () async {
    final tmp = await Directory.systemTemp.createTemp('srv');
    final audio = File('${tmp.path}/c.m4a')..writeAsBytesSync([1, 2, 3]);
    final calls = <String>[];
    final client = MockClient.streaming((req, body) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/api/sessions') {
        return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode({'id': 'remote1'}))), 200);
      }
      if (req.url.path.endsWith('/chunk')) {
        final out = jsonEncode({'added': [{'id': 's1', 'en': 'Hi', 'ko': '안녕', 't': '10:00:00', 'start': 30.0, 'end': 31.0}]});
        return http.StreamedResponse(Stream.value(utf8.encode(out)), 200);
      }
      if (req.url.path.endsWith('/predict')) {
        return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode({'context': 'c', 'at': '1', 'items': []}))), 200);
      }
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
    });
    final settings = AppSettings()
      ..backend = BackendMode.server
      ..serverUrl = 'http://pc:8765/';
    final b = buildBackend(settings, client: client) as ServerBackend;
    final s = Session.create();
    final segs = await b.ingest(s, audio, 30);
    expect(segs.single.ko, '안녕');
    final p = await b.predict(s);
    expect(p.context, 'c');
    expect(calls, ['POST /api/sessions', 'POST /api/sessions/remote1/chunk', 'POST /api/sessions/remote1/predict']);
    await tmp.delete(recursive: true);
  });

  test('settings round-trip and glossary parsing', () {
    final s = AppSettings()
      ..backend = BackendMode.server
      ..chunkSeconds = 60
      ..glossary = {'a': 'b'}
      ..driveRootFolder = '강의록2';
    final s2 = AppSettings()..applyPrefsJson(jsonDecode(jsonEncode(s.toPrefsJson())) as Map<String, dynamic>);
    expect(s2.backend, BackendMode.server);
    expect(s2.chunkSeconds, 60);
    expect(s2.glossary, {'a': 'b'});
    expect(s2.driveRootFolder, '강의록2');
    expect(parseGlossary('x = y\n\nno-eq\n = v\nk = \n a=b=c '), {'x': 'y', 'a': 'b=c'});
  });
}
