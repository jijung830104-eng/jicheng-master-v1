import 'dart:convert';

/// One transcribed utterance. Field names mirror the original recorder's JSON
/// (`id`, `en`, `ko`, `t`, `speaker`) so old files load unchanged.
class Segment {
  Segment({
    required this.id,
    required this.en,
    this.ko = '',
    this.t = '',
    this.speaker,
    this.start,
    this.end,
  });

  final String id;
  String en;
  String ko;
  String t;
  String? speaker;
  double? start;
  double? end;

  Map<String, dynamic> toJson() => {
        'id': id,
        'en': en,
        'ko': ko,
        't': t,
        'speaker': speaker,
        'start': start,
        'end': end,
        'text': en,
      };

  Map<String, dynamic> toLegacyJson() =>
      {'id': id, 'en': en, 'ko': ko, 't': t, 'speaker': speaker};

  factory Segment.fromJson(Map<String, dynamic> d) => Segment(
        id: (d['id'] ?? '').toString(),
        en: (d['en'] ?? d['text'] ?? '') as String,
        ko: (d['ko'] ?? '') as String,
        t: (d['t'] ?? '') as String,
        speaker: d['speaker'] as String?,
        start: (d['start'] as num?)?.toDouble(),
        end: (d['end'] as num?)?.toDouble(),
      );
}

class TopicPrediction {
  TopicPrediction({required this.topic, required this.question, this.link = ''});
  final String topic;
  final String question;
  final String link;

  Map<String, dynamic> toJson() => {'topic': topic, 'question': question, 'link': link};
  factory TopicPrediction.fromJson(Map<String, dynamic> d) => TopicPrediction(
        topic: (d['topic'] ?? '') as String,
        question: (d['question'] ?? '') as String,
        link: (d['link'] ?? '') as String,
      );
}

class Prediction {
  Prediction({required this.context, required this.items, this.at = ''});
  final String context;
  final List<TopicPrediction> items;
  final String at;

  Map<String, dynamic> toJson() =>
      {'context': context, 'at': at, 'items': items.map((e) => e.toJson()).toList()};
  factory Prediction.fromJson(Map<String, dynamic> d) => Prediction(
        context: (d['context'] ?? '') as String,
        at: (d['at'] ?? '') as String,
        items: ((d['items'] ?? []) as List)
            .map((e) => TopicPrediction.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

String sessionIdFor(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

String clockFor(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

class Session {
  Session({
    required this.id,
    this.title = '',
    this.srcLang = 'en',
    this.tgtLang = 'ko',
    List<Segment>? segments,
    this.summaryMd = '',
    this.prediction,
    this.createdAt = '',
    this.chunkCount = 0,
    this.driveFolderId,
  }) : segments = segments ?? [];

  final String id;
  String title;
  String srcLang;
  String tgtLang;
  final List<Segment> segments;
  String summaryMd;
  Prediction? prediction;
  String createdAt;
  int chunkCount;

  /// Drive folder that holds this session's files, once synced.
  String? driveFolderId;

  factory Session.create({String title = '', String srcLang = 'en', String tgtLang = 'ko', DateTime? now}) {
    final t = now ?? DateTime.now();
    return Session(
      id: sessionIdFor(t),
      title: title,
      srcLang: srcLang,
      tgtLang: tgtLang,
      createdAt: t.toIso8601String().split('.').first,
    );
  }

  String nextSegmentId() => 's${segments.length + 1}';

  Segment addSegment(String text, {double? start, double? end, DateTime? now}) {
    final s = Segment(
      id: nextSegmentId(),
      en: text.trim(),
      t: clockFor(now ?? DateTime.now()),
      start: start,
      end: end,
    );
    segments.add(s);
    return s;
  }

  String transcriptText({int? lastN, bool withTranslation = false}) {
    final segs = lastN == null || lastN >= segments.length
        ? segments
        : segments.sublist(segments.length - lastN);
    return segs.map((s) {
      var line = s.t.isNotEmpty ? '[${s.t}] ${s.en}' : s.en;
      if (withTranslation && s.ko.isNotEmpty) line += '\n    KO: ${s.ko}';
      return line;
    }).join('\n');
  }

  Map<String, dynamic> toJson() => {
        'version': 3,
        'id': id,
        'title': title,
        'src_lang': srcLang,
        'tgt_lang': tgtLang,
        'created_at': createdAt,
        'chunk_count': chunkCount,
        'summary_md': summaryMd,
        'prediction': prediction?.toJson(),
        'drive_folder_id': driveFolderId,
        'segments': segments.map((s) => s.toJson()).toList(),
      };

  /// The exact shape the original app wrote: {summary_md, segments[id,en,ko,t,speaker]}.
  String toLegacyJson() => const JsonEncoder.withIndent('  ').convert({
        'summary_md': summaryMd,
        'segments': segments.map((s) => s.toLegacyJson()).toList(),
      });

  /// Loads v3 (ours), v2 ({summary_md, segments}) or v1 (bare list) JSON.
  factory Session.fromJson(dynamic data, {String sessionId = ''}) {
    if (data is List) {
      final s = Session(id: sessionId.isEmpty ? 'imported' : sessionId);
      for (final d in data) {
        s.segments.add(Segment.fromJson(d as Map<String, dynamic>));
      }
      return s;
    }
    if (data is! Map<String, dynamic>) {
      throw const FormatException('unrecognised session JSON');
    }
    final s = Session(
      id: (data['id'] as String?) ?? (sessionId.isEmpty ? 'imported' : sessionId),
      title: (data['title'] ?? '') as String,
      srcLang: (data['src_lang'] ?? 'en') as String,
      tgtLang: (data['tgt_lang'] ?? 'ko') as String,
      createdAt: (data['created_at'] ?? '') as String,
      chunkCount: (data['chunk_count'] ?? 0) as int,
      summaryMd: (data['summary_md'] ?? '') as String,
      driveFolderId: data['drive_folder_id'] as String?,
    );
    for (final d in (data['segments'] ?? []) as List) {
      s.segments.add(Segment.fromJson(d as Map<String, dynamic>));
    }
    if (data['prediction'] != null) {
      s.prediction = Prediction.fromJson(data['prediction'] as Map<String, dynamic>);
    }
    return s;
  }
}
