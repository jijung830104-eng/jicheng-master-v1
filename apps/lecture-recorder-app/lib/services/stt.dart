import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class Utterance {
  Utterance(this.text, {this.start, this.end});
  final String text;
  final double? start;
  final double? end;
}

abstract class SttProvider {
  String get name;
  Future<List<Utterance>> transcribe(File audio, String language);
}

/// POST /audio/transcriptions - OpenAI Whisper API or any compatible server
/// (speaches, faster-whisper-server, a LAN box with a GPU...).
class OpenAiCompatibleStt implements SttProvider {
  OpenAiCompatibleStt({required this.baseUrl, required this.apiKey, this.model = 'whisper-1', http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl;
  final String apiKey;
  final String model;
  final http.Client _client;

  @override
  String get name => 'openai';

  @override
  Future<List<Utterance>> transcribe(File audio, String language) async {
    final req = http.MultipartRequest('POST', Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/audio/transcriptions'));
    if (apiKey.isNotEmpty) req.headers['Authorization'] = 'Bearer $apiKey';
    req.fields['model'] = model;
    req.fields['language'] = language;
    req.fields['response_format'] = 'verbose_json';
    req.fields['timestamp_granularities[]'] = 'segment';
    req.files.add(await http.MultipartFile.fromPath('file', audio.path));
    final resp = await http.Response.fromStream(await _client.send(req).timeout(const Duration(minutes: 2)));
    if (resp.statusCode != 200) {
      throw HttpException('STT ${resp.statusCode}: ${resp.body}');
    }
    final body = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final segs = (body['segments'] as List?) ?? [];
    if (segs.isNotEmpty) {
      return segs
          .map((s) => s as Map<String, dynamic>)
          .where((s) => ((s['text'] ?? '') as String).trim().isNotEmpty)
          .map((s) => Utterance((s['text'] as String).trim(),
              start: (s['start'] as num?)?.toDouble(), end: (s['end'] as num?)?.toDouble()))
          .toList();
    }
    final text = ((body['text'] ?? '') as String).trim();
    return text.isEmpty ? [] : [Utterance(text)];
  }
}
