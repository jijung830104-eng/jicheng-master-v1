import '../models/session.dart';

/// Markdown rendering. Output matches the original recorder's 회의록 files.
String renderPredictionMd(Prediction p) {
  final b = StringBuffer('## 토픽 예측 가이드\n\n${p.context.trim()}\n\n');
  for (var i = 0; i < p.items.length; i++) {
    final it = p.items[i];
    b.writeln('${i + 1}. **${it.topic}**');
    b.writeln('   — *"${it.question}"*');
    if (it.link.isNotEmpty) b.writeln('   *(${it.link})*');
  }
  return '${b.toString().trimRight()}\n';
}

String renderTranscriptMd(Session s) {
  final b = StringBuffer('## 원문 transcript\n\n');
  for (final seg in s.segments) {
    b.writeln('**[${seg.t}]**');
    b.writeln('- ${s.srcLang.toUpperCase()}: ${seg.en}');
    if (seg.ko.isNotEmpty) b.writeln('- ${s.tgtLang.toUpperCase()}: ${seg.ko}');
    b.writeln();
  }
  return '${b.toString().trimRight()}\n';
}

String renderSessionMd(Session s) {
  final parts = <String>['# 회의록 ${s.id}', ''];
  if (s.title.isNotEmpty) parts.addAll(['_${s.title}_', '']);
  parts.addAll(['## 요약·강의록 (AI 생성)', '']);
  if (s.prediction != null && !s.summaryMd.contains('토픽 예측')) {
    parts.addAll([renderPredictionMd(s.prediction!), '---', '']);
  }
  parts.addAll([
    s.summaryMd.trim().isEmpty ? '_(요약 미생성)_' : s.summaryMd.trim(),
    '',
    '---',
    '',
    renderTranscriptMd(s),
  ]);
  return parts.join('\n');
}
