import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/text_format.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

/// One sent announcement (all its notification rows grouped).
class _Sent {
  _Sent(this.title, this.message, this.at);
  final String title;
  final String message;
  final DateTime? at;
  int recipients = 0;
}

class AnnouncementPage extends StatefulWidget {
  const AnnouncementPage({super.key});

  @override
  State<AnnouncementPage> createState() => _AnnouncementPageState();
}

class _AnnouncementPageState extends State<AnnouncementPage> {
  final _session = AdminSession.instance;
  final _title = TextEditingController();
  final _msg = TextEditingController();
  bool _sending = false;
  bool _recentLoading = true;
  List<_Sent> _recent = [];

  @override
  void initState() {
    super.initState();
    if (_session.stats.isEmpty) _session.refresh();
    _loadRecent();
  }

  @override
  void dispose() {
    _title.dispose();
    _msg.dispose();
    super.dispose();
  }

  /// Last 3 announcements from the notifications table. Each announcement is
  /// one row per student, so rows with the same title, message and minute
  /// are grouped. RLS may only return the admin's own rows (then: empty).
  Future<void> _loadRecent() async {
    try {
      final rows = await Supabase.instance.client
          .from('notifications')
          .select('title, message, created_at')
          .eq('type', 'announcement')
          .order('created_at', ascending: false)
          .limit(1000);
      final groups = <String, _Sent>{};
      for (final r in rows as List) {
        final at = wParse(r['created_at']);
        final key =
            '${r['title']}|${r['message']}|'
            '${at == null ? '' : at.toIso8601String().substring(0, 16)}';
        groups
                .putIfAbsent(
                  key,
                  () => _Sent(
                    r['title']?.toString() ?? '',
                    r['message']?.toString() ?? '',
                    at,
                  ),
                )
                .recipients +=
            1;
      }
      _recent = groups.values.take(3).toList();
    } catch (_) {
      _recent = [];
    }
    if (mounted) setState(() => _recentLoading = false);
  }

  Future<void> _send() async {
    final title = nxSentence(_title.text.trim());
    final msg = nxSentence(_msg.text.trim());
    if (title.isEmpty || msg.isEmpty) {
      wError(context, 'Write a title and a message first.');
      return;
    }
    final n = _session.students;
    final ok = await wConfirm(
      context,
      title: 'Send to all students?',
      message:
          '"$title" will go to ${n > 0 ? '$n students' : 'every student'} '
          'as a notification. You cannot unsend it.',
      confirm: 'Send now',
    );
    if (!ok || !mounted) return;
    setState(() => _sending = true);
    try {
      final sent = await _session.service.announce(title, msg);
      if (!mounted) return;
      wSuccess(context, 'Sent to $sent students.');
      _title.clear();
      _msg.clear();
      _loadRecent();
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not send. ${wErrorText(e)}');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _title.text.trim().isNotEmpty && _msg.text.trim().isNotEmpty;
    return AdminPage(
      route: AdminRoutes.announcement,
      crumbs: const [Crumb('Manage'), Crumb('Announcement')],
      children: [
        const WPageHeader(
          title: 'Announcement',
          description: 'Send a notification to every student on NexRide.',
        ),
        WSplit(
          mainFlex: 135,
          sideFlex: 100,
          minSide: 320,
          main: WCard(
            title: 'New announcement',
            subtitle: 'Students see it in their notifications straight away.',
            footer: Row(
              children: [
                Expanded(
                  child: ListenableBuilder(
                    listenable: _session,
                    builder: (_, _) => Row(
                      children: [
                        const Icon(
                          Icons.groups_outlined,
                          size: 16,
                          color: W.muted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _session.students > 0
                                ? 'Goes to ${_session.students} students'
                                : 'Goes to every student',
                            overflow: TextOverflow.ellipsis,
                            style: W.small,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                WButton(
                  'Cancel',
                  kind: WButtonKind.secondary,
                  onPressed: _sending
                      ? null
                      : () => wGo(context, AdminRoutes.dashboard),
                ),
                const SizedBox(width: 8),
                WButton(
                  'Send to all students',
                  icon: Icons.send_rounded,
                  busy: _sending,
                  onPressed: ready ? _send : null,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WField(
                  label: 'Title',
                  controller: _title,
                  maxLength: 60,
                  hint: 'e.g. Heavy rain this evening',
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                WField(
                  label: 'Message',
                  controller: _msg,
                  maxLength: 300,
                  lines: 6,
                  hint: 'What should every student know?',
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          side: WCard(
            title: 'Recent announcements',
            subtitle: 'The last 3 you sent',
            padding: EdgeInsets.zero,
            child: _recentLoading
                ? const WLoading(height: 160)
                : _recent.isEmpty
                ? const WEmpty(
                    'No announcements to show yet.',
                    icon: Icons.campaign_outlined,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < _recent.length; i++)
                        _recentRow(_recent[i], first: i == 0),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _recentRow(_Sent a, {required bool first}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    decoration: BoxDecoration(
      border: first ? null : const Border(top: BorderSide(color: W.divider)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const WIconSquare(
          Icons.campaign_outlined,
          bg: W.orangeBg,
          fg: W.orange,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                a.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: W.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                a.message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: W.small,
              ),
              const SizedBox(height: 6),
              Text(
                '${wAgoShort(a.at?.toIso8601String())} · '
                'Sent to ${a.recipients}',
                style: W.tiny,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
