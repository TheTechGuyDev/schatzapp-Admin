import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/nav_counts.dart';
import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart' show fmtDateTime, fmtTime, ts;
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/file_pick.dart';
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Support Chats: SchatzApp users chatting with the team from Help &
/// Support > Contact Support. The assistant answers first; an agent accepts
/// a chat to take over. Chats are kept for ever; only a Super Admin can
/// delete one.
class SupportChatsPage extends StatefulWidget {
  const SupportChatsPage({super.key});

  @override
  State<SupportChatsPage> createState() => _SupportChatsPageState();
}

class _SupportChatsPageState extends State<SupportChatsPage> {
  SupabaseClient get _sb => Supabase.instance.client;
  final _me = AdminSession.instance;

  List<Json>? _rows;
  Json? _open;
  List<Json>? _msgs;
  String _tab = 'waiting';
  final _text = TextEditingController();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _poll;
  bool _busy = false;

  static const _tabs = [
    ('waiting', 'Waiting'),
    ('answering', 'Answering'),
    ('ai', 'With AI'),
    ('resolved', 'Resolved'),
    ('closed', 'Closed'),
  ];

  bool get _canReply => _me.can('chats.manage');

  @override
  void initState() {
    super.initState();
    _load();
    // Live enough for a support desk: refresh every 5 seconds.
    _poll = Timer.periodic(const Duration(seconds: 5), (_) async {
      await _load();
      final o = _open;
      if (o != null) await _openChat(o, keep: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _text.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = asList(await _sb.rpc('admin_chats_list'));
      if (!mounted) return;
      setState(() {
        _rows = r;
        final o = _open;
        if (o != null) _open = r.where((x) => x['id'] == o['id']).firstOrNull ?? o;
      });
    } catch (e) {
      if (mounted && _rows == null) {
        setState(() => _rows = []);
        toast(context, friendlyError(e));
      }
    }
  }

  Future<void> _openChat(Json c, {bool keep = false}) async {
    if (!keep) {
      setState(() {
        _open = c;
        _msgs = null;
      });
    }
    try {
      final m = asList(await _sb.rpc('admin_chat_messages', params: {'p_case': c['id']}));
      if (!mounted || _open?['id'] != c['id']) return;
      final grew = (_msgs?.length ?? -1) != m.length;
      setState(() => _msgs = m);
      if (grew) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
        NavCounts.instance.refresh();
      }
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _do(String fn, [Map<String, dynamic>? extra]) async {
    final o = _open;
    if (o == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _sb.rpc(fn, params: {'p_case': o['id'], ...?extra});
      await _load();
      await _openChat(o, keep: true);
      NavCounts.instance.refresh();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reply() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _text.clear();
    await _do('admin_chat_reply', {'p_body': t});
  }

  Future<void> _attach() async {
    final o = _open;
    if (o == null || _busy) return;
    final f = await pickFile(accept: 'image/*,.pdf,.doc,.docx,.txt');
    if (f == null) return;
    final (name, bytes) = f;
    if (bytes.length > 10 * 1024 * 1024) {
      if (mounted) toast(context, 'File is too large (max 10 MB)');
      return;
    }
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final mime = switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'pdf' => 'application/pdf',
      'txt' => 'text/plain',
      _ => 'application/octet-stream',
    };
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final path = '${o['id']}/${DateTime.now().millisecondsSinceEpoch}_$safe';
    setState(() => _busy = true);
    try {
      await _sb.storage.from('app-support-files').uploadBinary(path, Uint8List.fromList(bytes),
          fileOptions: FileOptions(contentType: mime));
      await _sb.rpc('admin_chat_send_file', params: {
        'p_case': o['id'],
        'p_path': path,
        'p_name': name,
        'p_mime': mime,
        'p_size': bytes.length,
      });
      await _load();
      await _openChat(o, keep: true);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _openFile(Json m) async {
    try {
      final url = await _sb.storage.from('app-support-files').createSignedUrl('${m['file_path']}', 600);
      openUrl(url);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _delete() async {
    final o = _open;
    if (o == null) return;
    final r = await askReason(
      context,
      title: 'Delete chat ${o['case_no']}',
      message: 'The chat, its messages and files are removed for good, also for the user. Only Super Admins can do this.',
      confirm: 'Delete',
      danger: true,
    );
    if (r == null) return;
    try {
      await _sb.rpc('admin_chat_delete', params: {'p_case': o['id'], 'p_reason': r});
      setState(() {
        _open = null;
        _msgs = null;
      });
      await _load();
      if (mounted) toast(context, 'Chat deleted');
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _train() async {
    Json cur = {};
    try {
      cur = asJson(await _sb.rpc('admin_chat_ai_get'));
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
      return;
    }
    if (!mounted) return;
    final notes = TextEditingController(text: '${cur['notes'] ?? ''}');
    var on = cur['enabled'] != false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Train the SchatzApp assistant', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 560,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: on,
                onChanged: _canReply ? (v) => set(() => on = v) : null,
                title: const Text('Assistant answers users first'),
                subtitle: const Text('When off, every chat goes straight to the team.'),
              ),
              const SizedBox(height: 8),
              const Text('What should it know? Fees, limits, how features work, common questions and answers.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
              const SizedBox(height: 8),
              TextField(
                controller: notes,
                enabled: _canReply,
                minLines: 8,
                maxLines: 14,
                maxLength: 8000,
                decoration: fieldDecoration('e.g. Top ups arrive within minutes. To reset your PIN…'),
              ),
            ]),
          ),
          actions: [
            OutlineButtonBox(label: 'Cancel', onTap: () => Navigator.pop(c, false)),
            if (_canReply) PrimaryButton(label: 'Save', onTap: () => Navigator.pop(c, true)),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      await _sb.rpc('admin_chat_ai_save', params: {'p_enabled': on, 'p_notes': notes.text});
      if (mounted) toast(context, 'Assistant updated');
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  String _when(dynamic t) {
    final d = ts(t);
    if (d == null) return '';
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) return fmtTime(d);
    return fmtDateTime(d);
  }

  Widget _bubble(Json m) {
    final s = '${m['sender']}';
    if (s == 'system') {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Text('${m['body']}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        ),
      );
    }
    final team = s == 'agent' || s == 'ai';
    final who = switch (s) {
      'ai' => 'SchatzApp Assistant',
      'agent' => '${m['agent_name'] ?? 'Agent'}',
      _ => '${_open?['user_name'] ?? 'User'}',
    };
    return Align(
      alignment: team ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        decoration: BoxDecoration(
          color: team ? AppColors.brandSoft : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(
              s == 'ai'
                  ? Icons.smart_toy_outlined
                  : s == 'agent'
                      ? Icons.support_agent_rounded
                      : Icons.person_rounded,
              size: 15,
              color: team ? AppColors.brand : AppColors.text,
            ),
            const SizedBox(width: 4),
            Text(who,
                style: TextStyle(
                    color: team ? AppColors.brand : AppColors.text, fontWeight: FontWeight.w700, fontSize: 12)),
          ]),
          const SizedBox(height: 2),
          if ('${m['file_path'] ?? ''}'.isNotEmpty)
            InkWell(
              onTap: () => _openFile(m),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon('${m['file_mime']}'.startsWith('image/') ? Icons.image_outlined : Icons.insert_drive_file_outlined,
                    color: AppColors.brand, size: 19),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('${m['file_name'] ?? 'File'}',
                      style: const TextStyle(fontSize: 13, decoration: TextDecoration.underline)),
                ),
              ]),
            )
          else
            SelectableText('${m['body']}', style: const TextStyle(fontSize: 13, height: 1.35)),
          Align(
            alignment: Alignment.bottomRight,
            child: Text(_when(m['created_at']),
                style: const TextStyle(color: AppColors.textMuted, fontSize: 10.5)),
          ),
        ]),
      ),
    );
  }

  Widget _chat() {
    final o = _open;
    if (o == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(30),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.forum_outlined, color: AppColors.brand, size: 40),
            SizedBox(height: 10),
            Text('Pick a chat', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            SizedBox(height: 4),
            Text('Users write here from Help & Support > Contact Support.',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
          ]),
        ),
      );
    }
    final status = '${o['status']}';
    final mine = status == 'answering' && o['assigned_to'] == _me.userId;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
        child: Row(children: [
          Avatar(name: '${o['user_name']}', size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${o['user_name']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              Text(
                [
                  '${o['case_no']}',
                  if ('${o['topic'] ?? ''}'.isNotEmpty) '${o['topic']}',
                  switch (status) {
                    'ai' => 'Assistant answering',
                    'waiting' => 'Waiting for an agent',
                    'answering' => 'Answering: ${o['assigned_name'] ?? ''}',
                    'resolved' => 'Resolved',
                    _ => 'Closed${o['close_reason'] != null ? ' (${o['close_reason']})' : ''}',
                  },
                ].join(' · '),
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
              ),
            ]),
          ),
          if (_canReply && !mine && status != 'answering')
            PrimaryButton(label: 'Accept', icon: Icons.login_rounded, onTap: _busy ? null : () => _do('admin_chat_accept')),
          if (_canReply && status == 'answering' && !mine)
            OutlineButtonBox(label: 'Take over', icon: Icons.login_rounded, onTap: _busy ? null : () => _do('admin_chat_accept')),
          if (_canReply && status == 'answering') ...[
            const SizedBox(width: 8),
            PrimaryButton(
                label: 'Resolve',
                icon: Icons.check_circle_outline_rounded,
                onTap: _busy ? null : () => _do('admin_chat_resolve')),
          ],
          if (_me.isSuper)
            IconButton(
              tooltip: 'Delete chat (Super Admin)',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
            ),
        ]),
      ),
      const Divider(height: 1, color: AppColors.border),
      Expanded(
        child: Container(
          color: AppColors.background,
          child: _msgs == null
              ? const Center(child: CircularProgressIndicator(color: AppColors.brand))
              : ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  children: [for (final m in _msgs!) _bubble(m)],
                ),
        ),
      ),
      if (_canReply)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            IconButton(
              tooltip: 'Send a photo or file',
              onPressed: _busy ? null : _attach,
              icon: const Icon(Icons.attach_file_rounded, color: AppColors.brand),
            ),
            Expanded(
              child: TextField(
                controller: _text,
                minLines: 1,
                maxLines: 4,
                onSubmitted: (_) => _reply(),
                style: const TextStyle(fontSize: 13),
                decoration: fieldDecoration('Reply to ${o['user_name']}'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _busy ? null : _reply,
              style: IconButton.styleFrom(backgroundColor: AppColors.brand),
              icon: const Icon(Icons.send_rounded, color: Colors.white),
            ),
          ]),
        ),
    ]);
  }

  Widget _list() {
    final all = _rows;
    final q = _search.text.trim().toLowerCase();
    final rows = all
        ?.where((r) => '${r['status']}' == _tab)
        .where((r) => q.isEmpty ||
            '${r['user_name']} ${r['username']} ${r['phone']} ${r['case_no']} ${r['topic']} ${r['last_body']}'
                .toLowerCase()
                .contains(q))
        .toList();
    int count(String t) => all?.where((r) => '${r['status']}' == t).length ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontSize: 13),
        decoration: fieldDecoration('Search users, case numbers or messages',
            prefix: const Icon(Icons.search_rounded, size: 18)),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (k, l) in _tabs)
          ChoiceChip(
            label: Text(count(k) > 0 ? '$l (${count(k)})' : l, style: const TextStyle(fontSize: 12)),
            selected: _tab == k,
            selectedColor: AppColors.brandSoft,
            onSelected: (_) => setState(() => _tab = k),
          ),
      ]),
      const SizedBox(height: 10),
      if (rows == null)
        const Padding(
          padding: EdgeInsets.all(30),
          child: Center(child: CircularProgressIndicator(color: AppColors.brand)),
        )
      else if (rows.isEmpty)
        const Padding(
          padding: EdgeInsets.all(30),
          child: Text('Nothing here.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSecondary)),
        )
      else
        for (final r in rows)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openChat(r),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _open?['id'] == r['id'] ? AppColors.brandSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(children: [
                Avatar(name: '${r['user_name']}', size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${r['user_name']}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    Text(
                      '${r['last_sender'] == 'agent' ? 'Agent: ' : r['last_sender'] == 'ai' ? 'Assistant: ' : ''}${r['last_body'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                    ),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_when(r['last_at']), style: const TextStyle(color: AppColors.textMuted, fontSize: 10.5)),
                  if (((r['unread'] as num?) ?? 0) > 0 && r['status'] != 'resolved' && r['status'] != 'closed')
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
                      child: Text('${r['unread']}',
                          style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
                    ),
                ]),
              ]),
            ),
          ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final h = (MediaQuery.sizeOf(context).height - 190).clamp(480.0, 2000.0);
    return PageBody(children: [
      Row(children: [
        const Expanded(
          child: Text('Chats are kept for ever. Only a Super Admin can delete one.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
        ),
        OutlineButtonBox(label: 'Train AI', icon: Icons.smart_toy_outlined, onTap: _train),
      ]),
      const SizedBox(height: 14),
      if (wide)
        SizedBox(
          height: h,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(width: 360, child: AppCard(padding: 14, child: SingleChildScrollView(child: _list()))),
            const SizedBox(width: 16),
            Expanded(child: AppCard(padding: 0, child: _chat())),
          ]),
        )
      else if (_open == null)
        AppCard(padding: 14, child: _list())
      else
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                _open = null;
                _msgs = null;
              }),
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('All chats'),
            ),
          ),
          SizedBox(height: h, child: AppCard(padding: 0, child: _chat())),
        ]),
    ]);
  }
}
