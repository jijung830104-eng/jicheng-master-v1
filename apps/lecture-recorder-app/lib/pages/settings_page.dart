import 'dart:convert';

import 'package:flutter/material.dart';

import '../main.dart';
import '../services/settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late AppSettings s;
  late final Map<String, TextEditingController> t;
  String? driveStatus;

  @override
  void initState() {
    super.initState();
    s = AppScope.of(context).settings;
    t = {
      'serverUrl': TextEditingController(text: s.serverUrl),
      'sttBaseUrl': TextEditingController(text: s.sttBaseUrl),
      'sttModel': TextEditingController(text: s.sttModel),
      'sttApiKey': TextEditingController(text: s.sttApiKey),
      'anthropicApiKey': TextEditingController(text: s.anthropicApiKey),
      'llmModel': TextEditingController(text: s.llmModel),
      'profile': TextEditingController(text: s.profile),
      'glossary': TextEditingController(text: s.glossary.entries.map((e) => '${e.key} = ${e.value}').join('\n')),
      'driveRootFolder': TextEditingController(text: s.driveRootFolder),
      'googleDesktopClientId': TextEditingController(text: s.googleDesktopClientId),
      'googleDesktopClientSecret': TextEditingController(text: s.googleDesktopClientSecret),
      'googleServerClientId': TextEditingController(text: s.googleServerClientId),
    };
  }

  @override
  void dispose() {
    for (final c in t.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final settingsStore = AppScope.of(context).settingsStore;
    s.serverUrl = t['serverUrl']!.text.trim();
    s.sttBaseUrl = t['sttBaseUrl']!.text.trim();
    s.sttModel = t['sttModel']!.text.trim();
    s.sttApiKey = t['sttApiKey']!.text.trim();
    s.anthropicApiKey = t['anthropicApiKey']!.text.trim();
    s.llmModel = t['llmModel']!.text.trim().isEmpty ? 'claude-opus-5-5' : t['llmModel']!.text.trim();
    s.profile = t['profile']!.text;
    s.glossary = parseGlossary(t['glossary']!.text);
    s.driveRootFolder = t['driveRootFolder']!.text.trim();
    s.googleDesktopClientId = t['googleDesktopClientId']!.text.trim();
    s.googleDesktopClientSecret = t['googleDesktopClientSecret']!.text.trim();
    s.googleServerClientId = t['googleServerClientId']!.text.trim();
    await settingsStore.save(s);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('저장했습니다')));
  }

  Future<void> _driveSignIn() async {
    await _save();
    final drive = AppScope.of(context).drive;
    setState(() => driveStatus = '로그인 중…');
    try {
      await drive.signIn();
      setState(() => driveStatus = '연결됨: ${drive.accountLabel}');
    } catch (e) {
      setState(() => driveStatus = '실패: $e');
    }
  }

  Widget _field(String key, String label, {bool secret = false, int lines = 1, String? hint}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          controller: t[key],
          obscureText: secret,
          maxLines: lines,
          decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final drive = AppScope.of(context).drive;
    return Scaffold(
      appBar: AppBar(title: const Text('설정'), actions: [IconButton(icon: const Icon(Icons.save), onPressed: _save)]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('처리 방식', style: Theme.of(context).textTheme.titleMedium),
          SegmentedButton<BackendMode>(
            segments: const [
              ButtonSegment(value: BackendMode.direct, label: Text('이 기기에서 직접 (API 키)')),
              ButtonSegment(value: BackendMode.server, label: Text('PC 서버 경유')),
            ],
            selected: {s.backend},
            onSelectionChanged: (v) => setState(() => s.backend = v.first),
          ),
          if (s.backend == BackendMode.server) _field('serverUrl', '서버 주소', hint: 'http://192.168.0.10:8765'),
          if (s.backend == BackendMode.direct) ...[
            const SizedBox(height: 12),
            Text('음성 인식 (STT)', style: Theme.of(context).textTheme.titleMedium),
            DropdownButtonFormField<SttMode>(
              initialValue: s.stt,
              items: const [
                DropdownMenuItem(value: SttMode.openai, child: Text('OpenAI 호환 Whisper API')),
                DropdownMenuItem(value: SttMode.none, child: Text('없음 (텍스트 입력만)')),
              ],
              onChanged: (v) => setState(() => s.stt = v ?? SttMode.openai),
            ),
            if (s.stt == SttMode.openai) ...[
              _field('sttBaseUrl', 'STT 서버 URL', hint: 'https://api.openai.com/v1'),
              _field('sttModel', 'STT 모델', hint: 'whisper-1'),
              _field('sttApiKey', 'STT API 키', secret: true),
            ],
            const SizedBox(height: 12),
            Text('Claude', style: Theme.of(context).textTheme.titleMedium),
            _field('anthropicApiKey', 'Anthropic API 키', secret: true),
            _field('llmModel', '모델', hint: 'claude-opus-5-5'),
            SwitchListTile(
              title: const Text('안전 분류기 거부 시 대체 모델로 자동 재시도 (fallbacks)'),
              value: s.fallbacks,
              onChanged: (v) => setState(() => s.fallbacks = v),
            ),
          ],
          const SizedBox(height: 12),
          Text('녹음', style: Theme.of(context).textTheme.titleMedium),
          Row(children: [
            const Text('청크 길이'),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: s.chunkSeconds,
              items: const [15, 30, 60].map((v) => DropdownMenuItem(value: v, child: Text('$v초'))).toList(),
              onChanged: (v) => setState(() => s.chunkSeconds = v ?? 30),
            ),
            const SizedBox(width: 24),
            const Text('자동 토픽 예측'),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: s.autoPredictMinutes,
              items: const [0, 2, 5, 10].map((v) => DropdownMenuItem(value: v, child: Text(v == 0 ? '끔' : '$v분'))).toList(),
              onChanged: (v) => setState(() => s.autoPredictMinutes = v ?? 5),
            ),
          ]),
          Row(children: [
            const Text('원문 → 번역'),
            const SizedBox(width: 12),
            DropdownButton<String>(
              value: s.srcLang,
              items: const ['en', 'ko', 'ja', 'zh'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) => setState(() => s.srcLang = v ?? 'en'),
            ),
            const Text(' → '),
            DropdownButton<String>(
              value: s.tgtLang,
              items: const ['ko', 'en', 'ja', 'zh'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) => setState(() => s.tgtLang = v ?? 'ko'),
            ),
          ]),
          const SizedBox(height: 12),
          Text('청취자 프로필 (토픽 예측·요약 개인화)', style: Theme.of(context).textTheme.titleMedium),
          _field('profile', '프로필', lines: 6, hint: '예: 20년차 한의사, Jin-Q EMR 개발 중, 미국 진출(NIW) 준비…'),
          _field('glossary', '용어집 (한 줄에 하나: 원어 = 번역)', lines: 4, hint: 'transformation plan = 전환 계획(Transformation Plan)'),
          const SizedBox(height: 12),
          Text('Google Drive 저장', style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(title: const Text('요약 생성 후 내 Drive에 자동 저장'), value: s.driveEnabled, onChanged: (v) => setState(() => s.driveEnabled = v)),
          _field('driveRootFolder', 'Drive 상위 폴더 이름', hint: '강의록'),
          SwitchListTile(title: const Text('오디오 청크도 업로드'), value: s.driveUploadAudio, onChanged: (v) => setState(() => s.driveUploadAudio = v)),
          const Text('Windows: Google Cloud에서 만든 "데스크톱 앱" OAuth 클라이언트. Android: Google 로그인(선택: 웹 클라이언트 ID).', style: TextStyle(fontSize: 12)),
          _field('googleDesktopClientId', 'Windows OAuth 클라이언트 ID'),
          _field('googleDesktopClientSecret', 'Windows OAuth 클라이언트 보안 비밀', secret: true),
          _field('googleServerClientId', 'Android serverClientId (선택)'),
          Row(children: [
            FilledButton.tonal(onPressed: _driveSignIn, child: const Text('Google 로그인 / 연결 테스트')),
            const SizedBox(width: 12),
            if (drive.isSignedIn) TextButton(onPressed: () async { await drive.signOut(); setState(() => driveStatus = '연결 해제'); }, child: const Text('연결 해제')),
          ]),
          if (driveStatus != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(driveStatus!)),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('저장')),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// "term = rendering" per line; blank lines and lines without '=' are ignored.
Map<String, String> parseGlossary(String text) {
  final out = <String, String>{};
  for (final raw in const LineSplitter().convert(text)) {
    final i = raw.indexOf('=');
    if (i <= 0) continue;
    final k = raw.substring(0, i).trim();
    final v = raw.substring(i + 1).trim();
    if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
  }
  return out;
}
