import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../drivers/screens/driver_profile_screen.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../services/chat_service.dart';
import 'chat_screen.dart';

/// Messages tab: one row per booking chat.
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  final _service = ChatService();
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  String _q = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // Keep the list fresh while the tab stays open.
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await _service.addPeople(
        ChatService.mergeThreads(await _service.conversations()),
      );
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _error = null;
        _loading = false;
      });
      return;
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              _error = 'Could not load your messages. Pull down to try again.',
        );
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _open(Map<String, dynamic> c) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          bookingId: c['booking_id'].toString(),
          otherUserName: c['other_name']?.toString() ?? 'Student',
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final q = _q.toLowerCase();
    final list = _rows
        .where(
          (c) =>
              q.isEmpty ||
              '${c['other_name']} ${c['pickup']} ${c['destination']} ${c['last_content'] ?? ''}'
                  .toLowerCase()
                  .contains(q),
        )
        .toList();

    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            Container(
              color: Nx.purple,
              padding: EdgeInsets.fromLTRB(20, top + 14, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Messages',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 46,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: TextField(
                      onChanged: (v) => setState(() => _q = v),
                      style: const TextStyle(fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'Search conversations',
                        hintStyle: TextStyle(color: Nx.muted, fontSize: 14),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: Nx.muted,
                        ),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: _body(list),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(List<Map<String, dynamic>> list) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: Nx.purple)),
      );
    }
    if (_error != null) {
      return _empty(Icons.wifi_off_rounded, 'Something went wrong', _error!);
    }
    if (_rows.isEmpty) {
      return _empty(
        Icons.chat_bubble_outline_rounded,
        'No messages yet',
        'When you book a seat or someone books yours, you can chat with them here.',
      );
    }
    if (list.isEmpty) {
      return _empty(
        Icons.search_off_rounded,
        'No match',
        'Try another name or place.',
      );
    }

    return Container(
      decoration: Nx.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < list.length; i++)
            _row(list[i], last: i == list.length - 1),
        ],
      ),
    );
  }

  Widget _row(Map<String, dynamic> c, {required bool last}) {
    final name = c['other_name']?.toString() ?? 'Student';
    final tint = chatTint(name);
    final unread = (c['unread'] as num?)?.toInt() ?? 0;
    final at = DateTime.tryParse(c['last_at']?.toString() ?? '');
    final dep = DateTime.tryParse(c['departure_time']?.toString() ?? '')?.toLocal();
    final mine = c['last_sender']?.toString() == _service.currentUserId;
    final last0 = c['last_content']?.toString();
    final preview = last0 == null
        ? (c['booking_status'] == 'pending'
              ? 'Seat request · say hi'
              : 'No messages yet')
        : '${mine ? 'You: ' : ''}$last0';
    final route =
        '${chatPlace(c['pickup']?.toString())} → ${chatPlace(c['destination']?.toString())}'
        '${dep != null ? ' · ${chatRideTime(dep)}' : ''}';

    final isDriver = c['other_is_driver'] == true;
    return Semantics(
      button: true,
      label: '$name${unread > 0 ? ', $unread unread' : ''}',
      child: InkWell(
        onTap: () => _open(c),
        child: Container(
          constraints: const BoxConstraints(minHeight: 76),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            border: last
                ? null
                : const Border(bottom: BorderSide(color: Nx.line)),
          ),
          child: Row(
            children: [
              GestureDetector(
                onTap: isDriver
                    ? () =>
                          openDriverProfile(context, c['other_id']?.toString())
                    : null,
                child: EcoMedalAvatar(
                  driverId: isDriver ? c['other_id']?.toString() : null,
                  medalWidth: 20,
                  medalHeight: 24,
                  child: NxAvatar(
                    name: name,
                    size: 48,
                    background: tint.$1,
                    color: tint.$2,
                    photoUrl: c['other_photo']?.toString(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: GestureDetector(
                              onTap: isDriver
                                  ? () => openDriverProfile(
                                      context,
                                      c['other_id']?.toString(),
                                    )
                                  : null,
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (at != null)
                          Text(
                            chatListTime(at),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: unread > 0
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: unread > 0 ? Nx.purple : Nx.muted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      route,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Nx.purple,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: unread > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: unread > 0 ? Nx.ink : Nx.muted,
                            ),
                          ),
                        ),
                        if (unread > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            constraints: const BoxConstraints(minWidth: 20),
                            height: 20,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Nx.purple,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$unread',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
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

  Widget _empty(IconData icon, String title, String message) => Container(
    padding: const EdgeInsets.all(24),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        NxTint(
          icon: icon,
          color: Nx.pink,
          background: Nx.pinkSoft,
          size: 52,
          iconSize: 26,
          radius: 16,
        ),
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Nx.muted, height: 1.45),
        ),
      ],
    ),
  );
}
