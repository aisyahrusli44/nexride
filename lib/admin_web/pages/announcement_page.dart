import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/text_format.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

/// One sent announcement (from the Activity Log, or grouped notifications).
class _Sent {
  _Sent(this.title, this.message, this.at, this.audience, this.recipients);
  final String title;
  final String message;
  final DateTime? at;
  final String audience; // all | pax | drv
  int recipients;
}

const _groups = [
  ('all', 'All Students', Icons.groups_outlined),
  ('pax', 'Passengers', Icons.person_outline_rounded),
  ('drv', 'Verified Drivers', Icons.directions_car_outlined),
];

String _groupLabel(String a) =>
    _groups.firstWhere((g) => g.$1 == a, orElse: () => _groups.first).$2;

class AnnouncementPage extends StatefulWidget {
  const AnnouncementPage({super.key});

  @override
  State<AnnouncementPage> createState() => _AnnouncementPageState();
}

class _AnnouncementPageState extends State<AnnouncementPage> {
  final _session = AdminSession.instance;
  final _db = Supabase.instance.client;
  final _title = TextEditingController();
  final _msg = TextEditingController();
  String _aud = 'all';
  Map<String, int> _counts = {};
  bool _sending = false;
  bool _recentLoading = true;
  List<_Sent> _recent = [];

  @override
  void initState() {
    super.initState();
    if (_session.stats.isEmpty) _session.refresh();
    _loadCounts();
    _loadRecent();
  }

  @override
  void dispose() {
    _title.dispose();
    _msg.dispose();
    super.dispose();
  }

  Future<void> _loadCounts() async {
    try {
      final r = await _db.rpc('admin_announce_counts');
      final m = Map<String, dynamic>.from(r as Map);
      if (!mounted) return;
      setState(() {
        _counts = {for (final e in m.entries) e.key: (e.value as num?)?.toInt() ?? 0};
      });
    } catch (e) {
      debugPrint('Announcement counts failed: $e');
      if (mounted && _session.students > 0) {
        setState(() => _counts = {'all': _session.students});
      }
    }
  }

  /// Last 4 announcements. First from the Activity Log (has the group and
  /// count); if that fails, from the notifications table grouped by minute.
  Future<void> _loadRecent() async {
    try {
      final rows = await _db
          .from('activity_log')
          .select('created_at, details')
          .eq('target_type', 'announcement')
          .order('created_at', ascending: false)
          .limit(4);
      _recent = [
        for (final r in rows as List)
          () {
            final d = Map<String, dynamic>.from((r['details'] as Map?) ?? const {});
            return _Sent(
              d['title']?.toString() ?? 'Announcement',
              d['message']?.toString() ?? '',
              wParse(r['created_at']),
              d['audience']?.toString() ?? 'all',
              (d['sent_to'] as num?)?.toInt() ?? 0,
            );
          }(),
      ];
    } catch (e) {
      debugPrint('Recent announcements (log) failed: $e');
      try {
        final rows = await _db
            .from('notifications')
            .select('title, message, created_at')
            .eq('type', 'announcement')
            .order('created_at', ascending: false)
            .limit(1000);
        final groups = <String, _Sent>{};
        for (final r in rows as List) {
          final at = wParse(r['created_at']);
          final key = '${r['title']}|${r['message']}|'
              '${at == null ? '' : at.toIso8601String().substring(0, 16)}';
          groups
              .putIfAbsent(
                key,
                () => _Sent(r['title']?.toString() ?? '', r['message']?.toString() ?? '', at, 'all', 0),
              )
              .recipients += 1;
        }
        _recent = groups.values.take(4).toList();
      } catch (_) {
        _recent = [];
      }
    }
    if (mounted) setState(() => _recentLoading = false);
  }

  String _countText(String a) {
    final n = _counts[a];
    return n == null ? _groupLabel(a) : '$n ${_groupLabel(a)}';
  }

  Future<void> _send() async {
    final title = nxSentence(_title.text.trim());
    final msg = nxSentence(_msg.text.trim());
    if (title.isEmpty || msg.isEmpty) {
      wError(context, 'Write a Title and a Message first.');
      return;
    }
    final group = _groupLabel(_aud);
    final ok = await wConfirm(
      context,
      title: 'Send to $group?',
      message: '"$title" will go to ${_countText(_aud)} as a notification. You cannot unsend it.',
      confirm: 'Send Now',
    );
    if (!ok || !mounted) return;
    setState(() => _sending = true);
    try {
      final sent = await _session.service.announceTo(title, msg, _aud);
      if (!mounted) return;
      wSuccess(context, 'Announcement Sent to $sent $group.');
      _title.clear();
      _msg.clear();
      setState(() => _recentLoading = true);
      _loadRecent();
    } on PostgrestException catch (e) {
      debugPrint('Announcement failed: ${e.message}');
      if (mounted) {
        wError(context, e.hint == 'nexride_user' ? e.message : 'Could not send. Try again.');
      }
    } catch (e) {
      debugPrint('Announcement failed: $e');
      if (mounted) wError(context, 'Could not send. Try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = _groupLabel(_aud);
    return AdminPage(
      route: AdminRoutes.announcement,
      crumbs: const [Crumb('Manage'), Crumb('Announcement')],
      children: [
        WDetailsColumn(children: [
          const WPageHeader(
            title: 'Announcement',
            description: 'Send a notification to all students, Passengers or Verified Drivers.',
          ),
        ]),
        WDetailsLayout(
          main: WCard(
            title: 'New Announcement',
            subtitle: 'They see it in their Notifications and get a push straight away.',
            footer: Row(
              children: [
                Expanded(
                  child: Text('Goes to ${_countText(_aud)}', style: W.small, overflow: TextOverflow.ellipsis),
                ),
                WButton(
                  'Clear',
                  kind: WButtonKind.secondary,
                  onPressed: _sending
                      ? null
                      : () => setState(() {
                          _title.clear();
                          _msg.clear();
                        }),
                ),
                const SizedBox(width: 8),
                WButton(
                  'Send to $group',
                  icon: Icons.send_rounded,
                  busy: _sending,
                  onPressed: _sending ? null : _send,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const WCaption('Send To'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final g in _groups) _audienceChip(g.$1, g.$2, g.$3),
                  ],
                ),
                const SizedBox(height: 18),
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
                  lines: 5,
                  hint: 'What should they know?',
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 18),
                const WCaption('Preview'),
                const SizedBox(height: 8),
                _preview(),
              ],
            ),
          ),
          side: WCard(
            title: 'Recent Announcements',
            subtitle: 'The last 4 you sent',
            padding: EdgeInsets.zero,
            child: _recentLoading
                ? const WLoading(height: 160)
                : _recent.isEmpty
                ? const WEmpty('No announcements to show yet.', icon: Icons.campaign_outlined)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < _recent.length; i++) _recentRow(_recent[i], first: i == 0),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _audienceChip(String key, String label, IconData icon) {
    final on = _aud == key;
    final n = _counts[key];
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _aud = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? W.plum50 : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: on ? W.plum : W.border, width: on ? 1.5 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: on ? W.plum : W.muted),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: on ? W.plum : W.ink),
            ),
            if (n != null) ...[
              const SizedBox(width: 6),
              Text('$n', style: W.small.copyWith(color: on ? W.plum : W.muted)),
            ],
          ],
        ),
      ),
    );
  }

  /// Phone-style notification preview.
  Widget _preview() {
    final t = _title.text.trim();
    final m = _msg.text.trim();
    return Center(
      child: Container(
        width: 340,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1033),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: W.plum, borderRadius: BorderRadius.circular(9)),
                alignment: Alignment.center,
                child: const Icon(Icons.campaign_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Text('NexRide', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: W.plum)),
                        Spacer(),
                        Text('now', style: TextStyle(fontSize: 11, color: W.muted)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      t.isEmpty ? 'Your Title' : nxSentence(t),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: t.isEmpty ? W.muted : W.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      m.isEmpty ? 'Your message shows here.' : nxSentence(m),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: m.isEmpty ? W.muted : W.text2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recentRow(_Sent a, {required bool first}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    decoration: BoxDecoration(
      border: first ? null : const Border(top: BorderSide(color: W.divider)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                a.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: W.ink),
              ),
            ),
            const SizedBox(width: 8),
            WBadge(_groupLabel(a.audience), a.audience == 'drv' ? Tone.info : (a.audience == 'pax' ? Tone.success : Tone.plum)),
          ],
        ),
        if (a.message.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(a.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: W.small),
        ],
        const SizedBox(height: 6),
        Text(
          '${wAgoShort(a.at?.toIso8601String())} · Sent to ${a.recipients}',
          style: W.tiny,
        ),
      ],
    ),
  );
}
