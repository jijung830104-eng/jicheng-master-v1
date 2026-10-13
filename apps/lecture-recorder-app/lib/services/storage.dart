import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/session.dart';
import 'render.dart';

// Local session store: <documents>/LectureRecorder/sessions/<id>/
///   session.json   full state (v3)
//   <id>.md        회의록, same layout as the original app
//   <id>.json      legacy-compatible {summary_md, segments}
///   audio/NNNN.m4a recorded chunks
class LocalStore {
  LocalStore(this.root);

  final Directory root;

  static Future<LocalStore> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}LectureRecorder${Platform.pathSeparator}sessions');
    await dir.create(recursive: true);
    return LocalStore(dir);
  }

  Directory dirFor(String id) => Directory('${root.path}${Platform.pathSeparator}$id');
  Directory audioDirFor(String id) => Directory('${dirFor(id).path}${Platform.pathSeparator}audio');

  File sessionFile(String id) => File('${dirFor(id).path}${Platform.pathSeparator}session.json');
  File mdFile(String id) => File('${dirFor(id).path}${Platform.pathSeparator}$id.md');
  File legacyJsonFile(String id) => File('${dirFor(id).path}${Platform.pathSeparator}$id.json');

  Future<File> audioFile(String id, int index, String ext) async {
    final d = audioDirFor(id);
    await d.create(recursive: true);
    return File('${d.path}${Platform.pathSeparator}${index.toString().padLeft(4, '0')}.$ext');
  }

  Future<void> save(Session s) async {
    await dirFor(s.id).create(recursive: true);
    final tmp = File('${sessionFile(s.id).path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent(' ').convert(s.toJson()));
    await tmp.rename(sessionFile(s.id).path);
  }

  /// Writes the legacy-compatible .md and .json and returns them.
  Future<(File, File)> export(Session s) async {
    await dirFor(s.id).create(recursive: true);
    final md = mdFile(s.id)..writeAsStringSync(renderSessionMd(s));
    final js = legacyJsonFile(s.id)..writeAsStringSync(s.toLegacyJson());
    return (md, js);
  }

  Future<Session> load(String id) async {
    final f = sessionFile(id);
    if (!await f.exists()) throw StateError('session $id not found');
    return Session.fromJson(jsonDecode(await f.readAsString()), sessionId: id);
  }

  Future<void> delete(String id) async {
    final d = dirFor(id);
    if (await d.exists()) await d.delete(recursive: true);
  }

  Future<List<Session>> list() async {
    final out = <Session>[];
    if (!await root.exists()) return out;
    await for (final e in root.list()) {
      if (e is! Directory) continue;
      try {
        out.add(await load(e.uri.pathSegments.where((p) => p.isNotEmpty).last));
      } catch (_) {/* skip broken folders */}
    }
    out.sort((a, b) => b.id.compareTo(a.id));
    return out;
  }

  Future<List<File>> audioFiles(String id) async {
    final d = audioDirFor(id);
    if (!await d.exists()) return [];
    final files = await d.list().where((e) => e is File).cast<File>().toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }
}
