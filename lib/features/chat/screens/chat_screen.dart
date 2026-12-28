import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../payments/services/payment_service.dart';
import '../../navigation/nav_badges.dart';
import '../../drivers/screens/driver_profile_screen.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../services/chat_service.dart';

/// Chat for one booking, with quick replies.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.bookingId,
    this.otherUserName = '',
  });

  final String bookingId;
  final String otherUserName;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _service = ChatService();
  final _input = TextEditingController();
  final _scroll = ScrollController();

  /// All bookings of this passenger on this ride = one chat.
  late final Future<({List<String> ids, String current})> _thread = _service
      .thread(widget.bookingId);
  late final Stream<List<Map<String, dynamic>>> _stream = Stream.fromFuture(
    _thread,
  ).asyncExpand((t) => _service.watchMessages(t.ids));
  int _shown = 0;

  Map<String, dynamic> _ctx = {};
  bool _sending = false;
  String? _lastMarked;

  String get _me => _service.currentUserId;
  String get _name {
    final n = _ctx['other_name']?.toString() ?? widget.otherUserName;
    return n.trim().isEmpty ? 'Student' : n;
  }

  @override
  void initState() {
    super.initState();
    // No push banner for this chat while it is open.
    PushService.instance.openChatId = widget.bookingId;
    _loadContext();
    _markAll();
    _loadClose();
  }

  /// Chat closes 24 hours after the trip (server rule).
  DateTime? _closesAt;
  bool get _closed => _closesAt != null && DateTime.now().isAfter(_closesAt!);

  Future<void> _loadClose() async {
    try {
      final r = await Supabase.instance.client
          .rpc('chat_closes_at', params: {'p_booking': widget.bookingId});
      final t = r == null ? null : DateTime.tryParse(r.toString())?.toLocal();
      if (mounted) setState(() => _closesAt = t);
    } catch (e) {
      debugPrint('chat_closes_at: $e');
    }
  }

  Future<void> _markAll() async {
    final t = await _thread;
    for (final id in t.ids) {
      await _service.markRead(id);
    }
  }

  /// Newest message is at the bottom (offset 0 of the reversed list).
  void _scrollToNewest() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    if (PushService.instance.openChatId == widget.bookingId) {
      PushService.instance.openChatId = null;
    }
    NavBadges.instance.refreshMessages(); // update the Messages badge
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  String? _photo; // other person's profile photo
  String? _ecoName; // driver's eco badge name, if any

  Future<void> _loadContext() async {
    try {
      final c = await _service.context(widget.bookingId);
      if (mounted) setState(() => _ctx = c);
      final other = c['other_id']?.toString();
      if (other == null) return;
      final photo = await _service.photoOf(other);
      if (mounted) setState(() => _photo = photo);
      if (c['i_am_driver'] != true) {
        final level = await EcoMedalAvatar.levelOf(other);
        if (mounted) setState(() => _ecoName = EcoMedalAvatar.levelName(level));
      }
    } catch (_) {}
  }

  /// The other person is the driver: open their profile.
  void _openDriver() {
    final id = _ctx['other_id']?.toString();
    if (id == null || _ctx['i_am_driver'] == true) return;
    openDriverProfile(context, id);
  }

  /// Mark incoming messages as read whenever a new one arrives.
  void _markIfNeeded(List<Map<String, dynamic>> msgs) {
    final incoming = msgs.where(
      (m) => m['sender_id']?.toString() != _me && m['read_at'] == null,
    );
    if (incoming.isEmpty) return;
    final id = incoming.last['id']?.toString();
    if (id == _lastMarked) return;
    _lastMarked = id;
    _markAll();
  }

  Future<void> _send([String? quick]) async {
    final text = (quick ?? _input.text).trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    if (quick == null) _input.clear();
    try {
      final t = await _thread;
      await _service.sendMessage(bookingId: t.current, content: text);
    } catch (e) {
      if (quick == null && _input.text.isEmpty) _input.text = text;
      final closed = e.toString().contains('Chat closed');
      if (closed) _loadClose();
      if (mounted) {
        showAppSnack(
          context,
          closed
              ? 'Chat closed. Chats close 24 hours after the trip.'
              : 'Message not sent. Check your connection and try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _report() async {
    var category = 'behaviour';
    final details = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text('Report $_name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final c in const [
                ('behaviour', 'Rude messages or behaviour'),
                ('safety', 'I feel unsafe'),
                ('other', 'Something else'),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  onTap: () => setLocal(() => category = c.$1),
                  leading: Icon(
                    category == c.$1
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: category == c.$1 ? Nx.purple : Nx.faint,
                  ),
                  title: Text(c.$2),
                ),
              TextField(
                controller: details,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'What happened? (optional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: TextButton.styleFrom(foregroundColor: Nx.red),
              child: const Text('Send report'),
            ),
          ],
        ),
      ),
    );
    final text = details.text;
    details.dispose();
    if (ok != true) return;
    try {
      await PaymentService().reportIssue(
        category: category,
        reportedUserId: _ctx['other_id']?.toString(),
        rideId: _ctx['ride_id']?.toString(),
        bookingId: widget.bookingId,
        details: text,
      );
      if (mounted) {
        nxSuccess(
          context,
          'Report sent. The NexRide admin will review it. For emergencies call 999.',
        );
      }
    } catch (e) {
      if (mounted) {
        debugPrint('Send report failed: $e');
        showAppSnack(
          context,
          'Could not send report. Please try again.',
          success: false,
        );
      }
    }
  }

  String _dayLabel(DateTime t) {
    final l = t.toLocal();
    final now = DateTime.now();
    final d = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(l.year, l.month, l.day)).inDays;
    if (d == 0) return 'Today';
    if (d == 1) return 'Yesterday';
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${wd[l.weekday - 1]}, ${l.day} ${m[l.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final tint = chatTint(_name);
    final iAmDriver = _ctx['i_am_driver'] == true;
    final role = _ctx.isEmpty
        ? ''
        : iAmDriver
        ? 'Passenger · UPSI student'
        : [
            'Driver',
            ?_ecoName,
            if (_ctx['other_verified'] == true) 'Verified',
          ].join(' · ');

    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          // Header
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(16, top + 12, 16, 14),
            child: Row(
              children: [
                _circleButton(
                  Icons.arrow_back_rounded,
                  'Back',
                  () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: iAmDriver ? null : _openDriver,
                    child: Row(
                      children: [
                        EcoMedalAvatar(
                          driverId: !iAmDriver && _ctx.isNotEmpty
                              ? _ctx['other_id']?.toString()
                              : null,
                          medalWidth: 18,
                          medalHeight: 22,
                          child: NxAvatar(
                            name: _name,
                            size: 40,
                            background: tint.$1,
                            color: tint.$2,
                            photoUrl: _photo,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              if (role.isNotEmpty)
                                Text(
                                  role,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Nx.onPurpleMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More options',
                  onSelected: (v) {
                    if (v == 'report') _report();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'report',
                      child: Text('Report this user'),
                    ),
                  ],
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.more_horiz_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_ctx.isNotEmpty) _rideCard(),
          Container(
            width: double.infinity,
            color: const Color(0xFFF0FDF4),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: const Row(
              children: [
                Icon(Icons.shield_outlined, size: 16, color: Nx.green),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'For your safety, phone numbers and links are hidden in chat. '
                    'Pay and talk only in NexRide. Chat closes 24 hours after the trip.',
                    style: TextStyle(fontSize: 11.5, color: Nx.green, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
          // Messages
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _stream,
              builder: (context, snap) {
                if (snap.hasError) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Could not load messages.',
                        style: TextStyle(color: Nx.muted),
                      ),
                    ),
                  );
                }
                if (!snap.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(color: Nx.purple),
                  );
                }
                final msgs = snap.data!;
                final grew = msgs.length > _shown;
                _shown = msgs.length;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _markIfNeeded(msgs);
                  if (grew) _scrollToNewest();
                });
                if (msgs.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'Say hi to ${_name.split(' ').first}. Agree on the pickup spot here.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Nx.muted, fontSize: 13.5),
                      ),
                    ),
                  );
                }
                return _messageList(msgs);
              },
            ),
          ),
          if (_closed)
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: const Text(
                'Chat closed',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.subtle),
              ),
            )
          else
            _composer(),
        ],
      ),
    );
  }

  Widget _messageList(List<Map<String, dynamic>> msgs) {
    // Find my last message that was read, to show "Read" only once.
    String? lastReadMine;
    for (final m in msgs) {
      if (m['sender_id']?.toString() == _me && m['read_at'] != null) {
        lastReadMine = m['id']?.toString();
      }
    }

    final items = <Widget>[];
    String? lastDay;
    for (final m in msgs) {
      final t =
          DateTime.tryParse(m['created_at']?.toString() ?? '') ??
          DateTime.now();
      final day = _dayLabel(t);
      if (day != lastDay) {
        items.add(_daySeparator(day));
        lastDay = day;
      }
      final mine = m['sender_id']?.toString() == _me;
      items.add(
        _bubble(
          m['content']?.toString() ?? '',
          mine: mine,
          meta:
              '${chatTime(t)}${mine && m['id']?.toString() == lastReadMine ? ' · Read' : ''}',
        ),
      );
    }

    // reverse: true keeps the newest message at the bottom and in view.
    return ListView.separated(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, i) => items[items.length - 1 - i],
    );
  }

  Widget _daySeparator(String text) => Center(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFECECEE),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: Nx.muted,
        ),
      ),
    ),
  );

  Widget _bubble(String text, {required bool mine, required String meta}) {
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? Nx.purple : Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(mine ? 18 : 4),
                  bottomRight: Radius.circular(mine ? 4 : 18),
                ),
                boxShadow: mine
                    ? null
                    : const [
                        BoxShadow(
                          color: Color(0x0F111114),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
              ),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: mine ? Colors.white : Nx.ink,
                ),
              ),
            ),
            if (text.contains('[Phone Number Hidden]') || text.contains('[Link Hidden]')) ...[
              const SizedBox(height: 3),
              const Text(
                'Hidden by NexRide for safety',
                style: TextStyle(fontSize: 10.5, color: Color(0xFFDC2626), fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 3),
            Text(meta, style: const TextStyle(fontSize: 11, color: Nx.muted)),
          ],
        ),
      ),
    );
  }

  Widget _rideCard() {
    final dep = DateTime.tryParse(_ctx['departure_time']?.toString() ?? '')?.toLocal();
    final fare = (_ctx['fare'] as num?)?.toDouble();
    final status = _ctx['booking_status']?.toString() ?? '';
    final (label, fg, bg) = switch (status) {
      'pending' => ('Pending', Nx.amber, Nx.amberSoft),
      'accepted' => ('Accepted', Nx.green, Nx.greenSoft),
      'completed' => (
        'Completed',
        const Color(0xFF3F3F46),
        const Color(0xFFF4F4F5),
      ),
      'rejected' => ('Rejected', Nx.red, Nx.redSoft),
      'cancelled' => ('Cancelled', Nx.red, Nx.redSoft),
      _ => (status, Nx.subtle, const Color(0xFFF4F4F5)),
    };
    final parts = [
      if (dep != null) nxFriendlyDateTime(dep),
      if (fare != null) 'RM ${fare.toStringAsFixed(2)}',
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: Nx.cardBox(),
      child: Row(
        children: [
          const NxIconTile(
            NxIcons.car,
            background: Nx.purpleSoft,
            size: 38,
            iconSize: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${chatPlace(_ctx['pickup']?.toString())} → ${chatPlace(_ctx['destination']?.toString())}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                Text(
                  parts.join(' · '),
                  style: const TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ],
            ),
          ),
          if (label.isNotEmpty) ...[
            const SizedBox(width: 8),
            NxPill(label, color: fg, background: bg),
          ],
        ],
      ),
    );
  }

  Widget _composer() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFECECEE))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 10, 0, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: 'Quick replies',
                child: SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: ChatService.quickReplies.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final q = ChatService.quickReplies[i];
                      return Material(
                        color: const Color(0xFFF9F7FB),
                        shape: const StadiumBorder(
                          side: BorderSide(color: Nx.purpleBorder, width: 1.5),
                        ),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: _sending ? null : () => _send(q),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Center(
                              child: Text(
                                q,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Nx.purple,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF4F4F5),
                          borderRadius: BorderRadius.circular(23),
                        ),
                        child: TextField(
                          controller: _input,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          style: const TextStyle(fontSize: 14),
                          decoration: const InputDecoration(
                            hintText: 'Type a message',
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      color: Nx.purple,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _sending ? null : () => _send(),
                        child: SizedBox(
                          width: 46,
                          height: 46,
                          child: _sending
                              ? const Padding(
                                  padding: EdgeInsets.all(13),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.send_rounded,
                                  color: Colors.white,
                                  size: 19,
                                  semanticLabel: 'Send message',
                                ),
                        ),
                      ),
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

  Widget _circleButton(IconData icon, String label, VoidCallback onTap) =>
      Material(
        color: Colors.white.withValues(alpha: 0.14),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              color: Colors.white,
              size: 20,
              semanticLabel: label,
            ),
          ),
        ),
      );
}
