import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum BackendMode { direct, server }

enum SttMode { openai, none }

/// Everything the user configures. Secrets live in the OS keystore
/// (flutter_secure_storage); the rest in shared preferences.
class AppSettings {
  BackendMode backend = BackendMode.direct;
  String serverUrl = 'http://127.0.0.1:8765';

  SttMode stt = SttMode.openai;
  String sttBaseUrl = 'https://api.openai.com/v1';
  String sttModel = 'whisper-1';
  String sttApiKey = '';

  String anthropicApiKey = '';
  String llmModel = 'claude-opus-5-5';
  String effortFast = 'low';
  String effortDeep = 'high';
  bool fallbacks = true;

  String srcLang = 'en';
  String tgtLang = 'ko';
  int chunkSeconds = 30;
  int autoPredictMinutes = 5;

  String profile = '';
  Map<String, String> glossary = {};

  // Google Drive
  bool driveEnabled = false;
  String driveRootFolder = '강의록';
  bool driveUploadAudio = true;
  String googleDesktopClientId = ''; // Windows: OAuth "Desktop app" client
  String googleDesktopClientSecret = '';
  String googleServerClientId = ''; // Android: web client id used as serverClientId (optional)

  Map<String, dynamic> toPrefsJson() => {
        'backend': backend.name,
        'serverUrl': serverUrl,
        'stt': stt.name,
        'sttBaseUrl': sttBaseUrl,
        'sttModel': sttModel,
        'llmModel': llmModel,
        'effortFast': effortFast,
        'effortDeep': effortDeep,
        'fallbacks': fallbacks,
        'srcLang': srcLang,
        'tgtLang': tgtLang,
        'chunkSeconds': chunkSeconds,
        'autoPredictMinutes': autoPredictMinutes,
        'profile': profile,
        'glossary': glossary,
        'driveEnabled': driveEnabled,
        'driveRootFolder': driveRootFolder,
        'driveUploadAudio': driveUploadAudio,
        'googleDesktopClientId': googleDesktopClientId,
        'googleServerClientId': googleServerClientId,
      };

  void applyPrefsJson(Map<String, dynamic> d) {
    backend = BackendMode.values.byName((d['backend'] ?? 'direct') as String);
    serverUrl = (d['serverUrl'] ?? serverUrl) as String;
    stt = SttMode.values.byName((d['stt'] ?? 'openai') as String);
    sttBaseUrl = (d['sttBaseUrl'] ?? sttBaseUrl) as String;
    sttModel = (d['sttModel'] ?? sttModel) as String;
    llmModel = (d['llmModel'] ?? llmModel) as String;
    effortFast = (d['effortFast'] ?? effortFast) as String;
    effortDeep = (d['effortDeep'] ?? effortDeep) as String;
    fallbacks = (d['fallbacks'] ?? fallbacks) as bool;
    srcLang = (d['srcLang'] ?? srcLang) as String;
    tgtLang = (d['tgtLang'] ?? tgtLang) as String;
    chunkSeconds = (d['chunkSeconds'] ?? chunkSeconds) as int;
    autoPredictMinutes = (d['autoPredictMinutes'] ?? autoPredictMinutes) as int;
    profile = (d['profile'] ?? profile) as String;
    glossary = Map<String, String>.from((d['glossary'] ?? {}) as Map);
    driveEnabled = (d['driveEnabled'] ?? driveEnabled) as bool;
    driveRootFolder = (d['driveRootFolder'] ?? driveRootFolder) as String;
    driveUploadAudio = (d['driveUploadAudio'] ?? driveUploadAudio) as bool;
    googleDesktopClientId = (d['googleDesktopClientId'] ?? googleDesktopClientId) as String;
    googleServerClientId = (d['googleServerClientId'] ?? googleServerClientId) as String;
  }
}

class SettingsStore {
  SettingsStore({FlutterSecureStorage? secure}) : _secure = secure ?? const FlutterSecureStorage();

  static const _prefsKey = 'lecture_settings_v1';
  final FlutterSecureStorage _secure;

  Future<AppSettings> load() async {
    final s = AppSettings();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null) {
      try {
        s.applyPrefsJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {/* keep defaults on a corrupt blob */}
    }
    s.sttApiKey = await _secure.read(key: 'stt_api_key') ?? '';
    s.anthropicApiKey = await _secure.read(key: 'anthropic_api_key') ?? '';
    s.googleDesktopClientSecret = await _secure.read(key: 'google_desktop_client_secret') ?? '';
    return s;
  }

  Future<void> save(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(s.toPrefsJson()));
    await _secure.write(key: 'stt_api_key', value: s.sttApiKey);
    await _secure.write(key: 'anthropic_api_key', value: s.anthropicApiKey);
    await _secure.write(key: 'google_desktop_client_secret', value: s.googleDesktopClientSecret);
  }

  /// Persisted Google OAuth credentials for the desktop (loopback) flow.
  Future<String?> readGoogleCredentials() => _secure.read(key: 'google_credentials');
  Future<void> writeGoogleCredentials(String? json) =>
      json == null ? _secure.delete(key: 'google_credentials') : _secure.write(key: 'google_credentials', value: json);
}
