import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart';
import '../models/session.dart';
import '../services/backend.dart';
import '../services/controller.dart';
import '../services/render.dart';

class RecordPage extends StatefulWidget {
  const RecordPage({super.key, required this.session});
  final Session session;

  @override
  State<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends State<RecordPage> {
  late SessionController c;
  final _scroll = ScrollController();
  final _title = TextEditingController();
  bool _autoScroll = true;

  @override
  void initState() {
    super.initState();
    final scope = AppScope.of(context);
    c = SessionController(
      session: widget.session,
      settings: scope.settings,
      store: scope.store,
      backend: buildBackend(scope.settings),
      drive: scope.drive,
    );
    _title.text = widget.session.title;
    c.addListener(_onChange);
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    if (_autoScroll && _scroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    c.dispose();
    _scroll.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (c.isRecording) {
        await c.stopRecording();
      } else {
        await c.startRecording();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('녹음 오류: $e')));
    }
  }

  Future<void> _copyMd() async {
    await Clipboard.setData(ClipboardData(text: renderSessionMd(c.session)));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('회의록 Markdown을 복사했습니다')));
  }

  @override
  Widget build(BuildContext context) {
    final s = c.session;
    final wide = MediaQuery.of(context).size.width > 800;
    final transcript = _TranscriptView(session: s, controller: _scroll);
    final side = _SidePanel(c: c, onCopy: _copyMd);
    return PopScope(
      canPop: !c.isRecording,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('녹음을 먼저 정지하세요')));
      },
      child: Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: _title,
            decoration: InputDecoration(hintText: s.id, border: InputBorder.none),
            onSubmitted: c.rename,
          ),
          actions: [
            IconButton(tooltip: '자동 스크롤', icon: Icon(_autoScroll ? Icons.vertical_align_bottom : Icons.pause), onPressed: () => setState(() => _autoScroll = !_autoScroll)),
            IconButton(tooltip: 'Markdown 복사', icon: const Icon(Icons.copy), onPressed: _copyMd),
          ],
        ),
        body: Column(
          children: [
            _StatusBar(c: c, onToggle: _toggle),
            if (c.error != null)
              MaterialBanner(
                content: Text(c.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                actions: [TextButton(onPressed: () => setState(() => c.error = null), child: const Text('닫기'))],
              ),
            Expanded(
              child: wide
                  ? Row(children: [Expanded(flex: 3, child: transcript), SizedBox(width: 380, child: side)])
                  : Column(children: [Expanded(flex: 3, child: transcript), SizedBox(height: 260, child: side)]),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.c, required this.onToggle});
  final SessionController c;
  final Future<void> Function() onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          FilledButton.icon(
            style: c.isRecording ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error) : null,
            onPressed: c.busySummary ? null : onToggle,
            icon: Icon(c.isRecording ? Icons.stop : Icons.fiber_manual_record),
            label: Text(c.isRecording ? '정지' : '녹음 시작'),
          ),
          const SizedBox(width: 12),
          if (c.isRecording)
            StreamBuilder<double>(
              stream: c.amplitude,
              builder: (_, snap) {
                final db = snap.data ?? -60; // dBFS
                final level = ((db + 60) / 60).clamp(0.0, 1.0);
                return SizedBox(width: 70, child: LinearProgressIndicator(value: level));
              },
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${c.status}${c.pendingChunks > 0 ? ' · 처리 대기 ${c.pendingChunks}' : ''} · ${c.session.segments.length}문장',
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _TranscriptView extends StatelessWidget {
  const _TranscriptView({required this.session, required this.controller});
  final Session session;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final ko = TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w500);
    if (session.segments.isEmpty) {
      return const Center(child: Text('녹음을 시작하면 원문과 번역이 여기에 쌓입니다.'));
    }
    return ListView.separated(
      controller: controller,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: session.segments.length,
      separatorBuilder: (_, _) => const Divider(height: 12),
      itemBuilder: (_, i) {
        final seg = session.segments[i];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('[${seg.t}] ${seg.id}', style: Theme.of(context).textTheme.labelSmall),
            SelectableText(seg.en),
            SelectableText(seg.ko.isEmpty ? '번역 중…' : seg.ko, style: seg.ko.isEmpty ? const TextStyle(fontStyle: FontStyle.italic) : ko),
          ],
        );
      },
    );
  }
}

class _SidePanel extends StatelessWidget {
  const _SidePanel({required this.c, required this.onCopy});
  final SessionController c;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final p = c.session.prediction;
    final driveOn = c.settings.driveEnabled;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Text('토픽 예측', style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            TextButton.icon(
              onPressed: c.busyPredict || c.session.segments.isEmpty ? null : c.predict,
              icon: c.busyPredict ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome, size: 16),
              label: const Text('지금 예측'),
            ),
          ],
        ),
        if (p == null)
          const Text('녹음이 쌓이면 다음 30~120초에 나올 주제와 질문을 제안합니다.', style: TextStyle(fontSize: 12))
        else ...[
          Text(p.context, style: const TextStyle(fontSize: 13)),
          for (var i = 0; i < p.items.length; i++) ...[
            const SizedBox(height: 6),
            Text('${i + 1}. ${p.items[i].topic}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            SelectableText('“${p.items[i].question}”', style: TextStyle(fontStyle: FontStyle.italic, color: Theme.of(context).colorScheme.primary, fontSize: 13)),
            if (p.items[i].link.isNotEmpty) Text(p.items[i].link, style: Theme.of(context).textTheme.labelSmall),
          ],
          Text('갱신 ${p.at}', style: Theme.of(context).textTheme.labelSmall),
        ],
        const Divider(height: 24),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: c.busySummary || c.session.segments.isEmpty ? null : c.summarize,
              icon: c.busySummary ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.summarize),
              label: const Text('요약 생성'),
            ),
            OutlinedButton.icon(
              onPressed: !driveOn || c.busyUpload || c.session.segments.isEmpty ? null : c.uploadToDrive,
              icon: c.busyUpload ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.cloud_upload),
              label: Text(driveOn ? 'Drive 저장' : 'Drive 꺼짐'),
            ),
            OutlinedButton.icon(onPressed: onCopy, icon: const Icon(Icons.copy), label: const Text('MD 복사')),
          ],
        ),
        if (c.session.driveFolderId != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Drive 폴더: ${c.settings.driveRootFolder}/${c.session.id}', style: Theme.of(context).textTheme.labelSmall)),
        if (c.session.summaryMd.isNotEmpty) ...[
          const Divider(height: 24),
          SelectableText(c.session.summaryMd, style: const TextStyle(fontSize: 12.5)),
        ],
      ],
    );
  }
}
