import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lecture_recorder/models/session.dart';
import 'package:lecture_recorder/services/render.dart';

void main() {
  const legacyV1 = '[{"start": 2.52, "end": 4.12, "text": "Regina, let\'s start with you.", "id": "s1", '
      '"en": "Regina, let\'s start with you.", "ko": "레지나 씨, 당신부터 시작하죠.", "t": "19:33:16", "speaker": null}]';
  const legacyV2 = '{"summary_md": "대표님의 배경...", "segments": ['
      '{"id": "s1", "en": "Hello, I\'m Caroline.", "ko": "안녕하세요, 캐롤라인입니다.", "t": "22:06:23", "speaker": "강사"},'
      '{"id": "s2", "en": "revolution defining our era.", "ko": "우리 시대를 정의하는 혁명.", "t": "22:06:45", "speaker": "강사"}]}';

  test('session id matches legacy naming', () {
    expect(sessionIdFor(DateTime(2026, 6, 11, 22, 45, 14)), '20260611_224514');
    expect(clockFor(DateTime(2026, 6, 11, 9, 5, 3)), '09:05:03');
  });

  test('loads legacy v1 list', () {
    final s = Session.fromJson(jsonDecode(legacyV1), sessionId: '20260430_193327');
    expect(s.id, '20260430_193327');
    expect(s.segments.single.start, 2.52);
    expect(s.segments.single.ko, startsWith('레지나'));
  });

  test('loads legacy v2 and round-trips the legacy shape', () {
    final s = Session.fromJson(jsonDecode(legacyV2), sessionId: '20260430_221155');
    expect(s.summaryMd, '대표님의 배경...');
    expect(s.segments.map((e) => e.id), ['s1', 's2']);
    final out = jsonDecode(s.toLegacyJson()) as Map<String, dynamic>;
    expect(out.keys.toSet(), {'summary_md', 'segments'});
    expect((out['segments'] as List).first.keys.toSet(), {'id', 'en', 'ko', 't', 'speaker'});
  });

  test('v3 round trip keeps prediction and drive folder', () {
    final s = Session.create(title: 't', now: DateTime(2026, 1, 2, 3, 4, 5));
    s.addSegment(' a ');
    s.addSegment('b');
    s.prediction = Prediction(context: 'ctx', items: [TopicPrediction(topic: 'x', question: 'q?', link: 'l')], at: '10:00:00');
    s.driveFolderId = 'abc';
    final s2 = Session.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect(s2.id, '20260102_030405');
    expect(s2.segments.map((e) => e.id), ['s1', 's2']);
    expect(s2.segments.first.en, 'a');
    expect(s2.prediction!.items.single.question, 'q?');
    expect(s2.driveFolderId, 'abc');
  });

  test('render matches legacy layout', () {
    final s = Session.fromJson(jsonDecode(legacyV2), sessionId: '20260430_221155');
    final md = renderSessionMd(s);
    expect(md, startsWith('# 회의록 20260430_221155\n\n## 요약·강의록 (AI 생성)\n'));
    expect(md, contains('## 원문 transcript'));
    expect(md, contains("**[22:06:23]**\n- EN: Hello, I'm Caroline.\n- KO: 안녕하세요, 캐롤라인입니다."));
  });

  test('render prediction', () {
    final md = renderPredictionMd(Prediction(context: 'now', items: [TopicPrediction(topic: 'A', question: 'Why?', link: 'Jin-Q')]));
    expect(md, startsWith('## 토픽 예측 가이드\n\nnow\n\n1. **A**'));
    expect(md, contains('— *"Why?"*'));
  });
}
