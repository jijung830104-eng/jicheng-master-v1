import 'package:flutter/material.dart';

import '../main.dart';
import '../models/session.dart';
import 'record_page.dart';
import 'settings_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Session> _sessions = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final list = await AppScope.of(context).store.list();
    if (!mounted) return;
    setState(() {
      _sessions = list;
      _loading = false;
    });
  }

  Future<void> _open(Session? s) async {
    final scope = AppScope.of(context);
    final session = s ?? Session.create(srcLang: scope.settings.srcLang, tgtLang: scope.settings.tgtLang);
    if (s == null) await scope.store.save(session);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RecordPage(session: session)));
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final ready = scope.settings.backend.name == 'server' || scope.settings.anthropicApiKey.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('강의 녹음·번역'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
              setState(() {});
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (!ready)
                  MaterialBanner(
                    content: const Text('설정에서 Claude API 키(또는 서버 주소)를 먼저 입력하세요.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())).then((_) => setState(() {})),
                        child: const Text('설정'),
                      ),
                    ],
                  ),
                Expanded(
                  child: _sessions.isEmpty
                      ? const Center(child: Text('아직 세션이 없습니다. 아래 버튼으로 녹음을 시작하세요.'))
                      : ListView.builder(
                          itemCount: _sessions.length,
                          itemBuilder: (_, i) {
                            final s = _sessions[i];
                            return ListTile(
                              leading: Icon(s.summaryMd.isNotEmpty ? Icons.article : Icons.mic_none),
                              title: Text(s.title.isEmpty ? s.id : '${s.title} · ${s.id}'),
                              subtitle: Text('${s.segments.length}문장${s.summaryMd.isNotEmpty ? ' · 요약 있음' : ''}${s.driveFolderId != null ? ' · Drive' : ''}'),
                              onTap: () => _open(s),
                              onLongPress: () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (c) => AlertDialog(
                                    title: const Text('세션 삭제'),
                                    content: Text('${s.id} 를 기기에서 삭제할까요? (Drive 사본은 남습니다)'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
                                      TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('삭제')),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await scope.store.delete(s.id);
                                  _refresh();
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(null),
        icon: const Icon(Icons.fiber_manual_record),
        label: const Text('새 녹음'),
      ),
    );
  }
}
