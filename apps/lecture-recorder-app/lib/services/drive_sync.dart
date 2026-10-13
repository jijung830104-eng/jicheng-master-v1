import 'dart:convert';
import 'dart:io';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart' as gauth;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../models/session.dart';
import 'settings.dart';
import 'storage.dart';

/// Uploads each session to the user's own Google Drive in a fixed layout:
///
//   <root folder, default "강의록">/
//     <YYYYMMDD_HHMMSS>/
//       <id>.md         회의록 (legacy layout)
//       <id>.json       {summary_md, segments}
///       session.json    full state
///       audio/NNNN.m4a  chunks (optional)
///
/// Only files this app created are visible to it (`drive.file` scope).
class DriveSync {
  DriveSync(this.settings, this.store, this.settingsStore);

  final AppSettings settings;
  final LocalStore store;
  final SettingsStore settingsStore;

  static const scopes = [drive.DriveApi.driveFileScope];
  static const folderMime = 'application/vnd.google-apps.folder';

  http.Client? _client;
  String? _rootId;
  String? accountLabel;

  bool get isSignedIn => _client != null;

  /// Android: Google Sign-In. Windows: OAuth loopback flow with the user's
  /// own "Desktop app" client id/secret, credentials cached in the keystore.
  Future<void> signIn({bool interactive = true}) async {
    if (Platform.isAndroid) {
      final gsi = GoogleSignIn.instance;
      await gsi.initialize(serverClientId: settings.googleServerClientId.isEmpty ? null : settings.googleServerClientId);
      GoogleSignInAccount? account = await gsi.attemptLightweightAuthentication();
      if (account == null && interactive) account = await gsi.authenticate(scopeHint: scopes);
      if (account == null) throw StateError('Google 로그인이 필요합니다');
      var authz = await account.authorizationClient.authorizationForScopes(scopes);
      if (authz == null && interactive) authz = await account.authorizationClient.authorizeScopes(scopes);
      if (authz == null) throw StateError('Drive 권한이 필요합니다');
      _client = authz.authClient(scopes: scopes);
      accountLabel = account.email;
      return;
    }
    // Desktop (Windows): googleapis_auth user-consent flow.
    if (settings.googleDesktopClientId.isEmpty) {
      throw StateError('설정에서 Google OAuth 데스크톱 클라이언트 ID를 입력하세요');
    }
    final clientId = gauth.ClientId(settings.googleDesktopClientId,
        settings.googleDesktopClientSecret.isEmpty ? null : settings.googleDesktopClientSecret);
    final cached = await settingsStore.readGoogleCredentials();
    if (cached != null) {
      try {
        final creds = gauth.AccessCredentials.fromJson(jsonDecode(cached) as Map<String, dynamic>);
        if (creds.refreshToken != null) {
          _client = gauth.autoRefreshingClient(clientId, creds, http.Client());
          accountLabel = 'Google (저장된 인증)';
          return;
        }
      } catch (_) {/* fall through to a fresh consent */}
    }
    if (!interactive) throw StateError('Google 인증이 필요합니다');
    final client = await gauth.clientViaUserConsent(clientId, scopes, (url) async {
      final uri = Uri.parse(url);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('브라우저를 열 수 없습니다: $url');
      }
    });
    await settingsStore.writeGoogleCredentials(jsonEncode(client.credentials.toJson()));
    _client = client;
    accountLabel = 'Google (데스크톱 인증)';
  }

  Future<void> signOut() async {
    _client?.close();
    _client = null;
    _rootId = null;
    accountLabel = null;
    await settingsStore.writeGoogleCredentials(null);
    if (Platform.isAndroid) await GoogleSignIn.instance.signOut();
  }

  drive.DriveApi get _api {
    final c = _client;
    if (c == null) throw StateError('Google Drive에 로그인되어 있지 않습니다');
    return drive.DriveApi(c);
  }

  Future<String> _ensureFolder(String name, {String? parent}) async {
    final q = "name = '${name.replaceAll("'", r"\'")}' and mimeType = '$folderMime' and trashed = false"
        "${parent == null ? '' : " and '$parent' in parents"}";
    final res = await _api.files.list(q: q, spaces: 'drive', $fields: 'files(id,name)');
    final found = res.files;
    if (found != null && found.isNotEmpty) return found.first.id!;
    final created = await _api.files.create(
      drive.File()
        ..name = name
        ..mimeType = folderMime
        ..parents = parent == null ? null : [parent],
      $fields: 'id',
    );
    return created.id!;
  }

  Future<String> _rootFolder() async =>
      _rootId ??= await _ensureFolder(settings.driveRootFolder.trim().isEmpty ? '강의록' : settings.driveRootFolder.trim());

  /// Creates or replaces a file by name inside [parent].
  Future<void> _put(String parent, File local, String mime) async {
    final name = local.uri.pathSegments.last;
    final existing = await _api.files.list(
      q: "name = '$name' and '$parent' in parents and trashed = false",
      spaces: 'drive',
      $fields: 'files(id)',
    );
    final media = drive.Media(local.openRead(), await local.length(), contentType: mime);
    final ids = existing.files;
    if (ids != null && ids.isNotEmpty) {
      await _api.files.update(drive.File(), ids.first.id!, uploadMedia: media, $fields: 'id');
    } else {
      await _api.files.create(drive.File()..name = name..parents = [parent], uploadMedia: media, $fields: 'id');
    }
  }

  /// Uploads the session's notes (and optionally audio). Returns the folder id.
  Future<String> upload(Session session, {bool withAudio = true, void Function(String)? onProgress}) async {
    final root = await _rootFolder();
    final folder = session.driveFolderId ?? await _ensureFolder(session.id, parent: root);
    session.driveFolderId = folder;
    final (md, js) = await store.export(session);
    onProgress?.call('회의록 업로드');
    await _put(folder, md, 'text/markdown');
    await _put(folder, js, 'application/json');
    await _put(folder, store.sessionFile(session.id), 'application/json');
    if (withAudio && settings.driveUploadAudio) {
      final files = await store.audioFiles(session.id);
      if (files.isNotEmpty) {
        final audioFolder = await _ensureFolder('audio', parent: folder);
        for (var i = 0; i < files.length; i++) {
          onProgress?.call('오디오 ${i + 1}/${files.length}');
          final f = files[i];
          await _put(audioFolder, f, f.path.endsWith('.wav') ? 'audio/wav' : 'audio/mp4');
        }
      }
    }
    return folder;
  }
}
