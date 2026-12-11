import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../ratings/screens/reviews_screen.dart';
import '../../ratings/widgets/rating_widgets.dart';
import '../../sustainability/services/eco_service.dart';

/// Public driver profile, seen by passengers.
/// Data comes from get_driver_public_profile(), which never returns phone,
/// email, licence or verification documents. The plate is only returned
/// after the driver accepted the viewer's booking.
class DriverProfileScreen extends StatefulWidget {
  const DriverProfileScreen({super.key, required this.driverId});

  final String driverId;

  @override
  State<DriverProfileScreen> createState() => _DriverProfileScreenState();
}

class _DriverProfileScreenState extends State<DriverProfileScreen> {
  Map<String, dynamic>? _p;
  bool _loading = true;
  bool _failed = false;

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final r = await Supabase.instance.client.rpc(
        'get_driver_public_profile',
        params: {'p_driver_id': widget.driverId},
      );
      if (!mounted) return;
      setState(() {
        _p = r is Map ? Map<String, dynamic>.from(r) : null;
        _failed = _p == null;
        _loading = false;
      });
    } catch (e) {
      debugPrint('get_driver_public_profile failed: $e');
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t.toLocal());
    if (d.inDays < 1) return 'Today';
    if (d.inDays == 1) return 'Yesterday';
    if (d.inDays < 7) return '${d.inDays} days ago';
    if (d.inDays < 14) return 'Last week';
    if (d.inDays < 31) return '${d.inDays ~/ 7} weeks ago';
    if (d.inDays < 60) return 'Last month';
    return '${d.inDays ~/ 30} months ago';
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(20, top + 14, 20, 64),
            child: Row(
              children: [
                Material(
                  color: Colors.white.withValues(alpha: 0.14),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                        size: 20,
                        semanticLabel: 'Back',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                const Text(
                  'Driver Profile',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
              child: _loading
                  ? Container(
                      padding: const EdgeInsets.all(40),
                      decoration: Nx.cardBox(),
                      child: const Center(
                        child: CircularProgressIndicator(color: Nx.purple),
                      ),
                    )
                  : _failed
                  ? _error()
                  : _body(_p!),
            ),
          ),
        ],
      ),
    );
  }

  Widget _error() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: Nx.cardBox(),
      child: Column(
        children: [
          const Text(
            'Couldn\'t load this profile.',
            style: TextStyle(color: Nx.muted, fontSize: 14),
          ),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Nx.purple),
            onPressed: _load,
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  Widget _body(Map<String, dynamic> p) {
    final name = (p['name']?.toString().trim().isNotEmpty ?? false)
        ? p['name'].toString()
        : 'Driver';
    final eco = (p['eco_level'] as num?)?.toInt() ?? 0;
    final level = eco >= 1 && eco <= kEcoLevels.length
        ? kEcoLevels[eco - 1]
        : null;
    final since = DateTime.tryParse(p['verified_since']?.toString() ?? '');
    final avg = (p['avg_rating'] as num?)?.toDouble();
    final count = (p['rating_count'] as num?)?.toInt() ?? 0;
    final rides = (p['rides_given'] as num?)?.toInt() ?? 0;
    final people = (p['avg_people'] as num?)?.toDouble();
    final peopleText = rides == 0 || people == null
        ? '-'
        : people.toStringAsFixed(1);

    final model = p['car_model']?.toString().trim() ?? '';
    final color = p['car_color']?.toString().trim() ?? '';
    final car = [model, color].where((s) => s.isNotEmpty).join(' · ');
    final plate = p['plate']?.toString().trim() ?? '';
    final seats = (p['seats'] as num?)?.toInt();

    final tags = (p['top_tags'] as List? ?? const [])
        .whereType<Map>()
        .take(4)
        .toList();
    final reviews = (p['recent_reviews'] as List? ?? const [])
        .whereType<Map>()
        .take(2)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Profile card
        Container(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          decoration: Nx.cardBox(),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  NxAvatar(
                    name: name,
                    size: 84,
                    photoUrl: p['avatar_url']?.toString(),
                  ),
                  if (level != null)
                    Positioned(
                      right: -8,
                      bottom: -6,
                      child: Semantics(
                        label: level.name,
                        child: Image.asset(
                          level.asset,
                          width: 30,
                          height: 36,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                name,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: [
                  _pill('Verified driver', Nx.greenSoft, Nx.green),
                  if (level != null)
                    _pill(
                      level.name,
                      const Color(0xFFDCFCE7),
                      const Color(0xFF14532D),
                    ),
                ],
              ),
              if (since != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Driving on NexRide since '
                  '${_months[since.toLocal().month - 1]} ${since.toLocal().year}',
                  style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
              ],
              const SizedBox(height: 16),
              Container(
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Nx.line)),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  children: [
                    _stat(
                      count == 0 || avg == null
                          ? '-'
                          : '${avg.toStringAsFixed(1)} ★',
                      '$count rating${count == 1 ? '' : 's'}',
                    ),
                    _stat('$rides', 'Rides given'),
                    _stat(peopleText, 'Avg people'),
                  ],
                ),
              ),
            ],
          ),
        ),

        // 2. Eco card
        if (level != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF14532D),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Image.asset(level.asset, width: 36, height: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${level.name} driver',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Usually shares the car with $peopleText people per '
                        'trip, so fewer cars on campus roads.',
                        style: const TextStyle(
                          color: Color(0xFFD1FAE5),
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],

        // 3. Car card
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          decoration: Nx.cardBox(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Car',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 6),
              _row('Model', car.isEmpty ? '-' : car),
              _row(
                'Plate',
                plate.isEmpty ? 'Shown after booking is accepted' : plate,
                muted: plate.isEmpty,
              ),
              _row(
                'Seats',
                seats == null
                    ? '-'
                    : 'Up to $seats passenger${seats == 1 ? '' : 's'}',
                last: true,
              ),
            ],
          ),
        ),

        // 4. Review tags
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in tags)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3E8F4),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    '${t['tag']} (${t['count']})',
                    style: const TextStyle(
                      color: Color(0xFF6B2D6F),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],

        // 5. Recent reviews
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Recent reviews',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ReviewsScreen(
                    userId: widget.driverId,
                    startAsDriver: true,
                  ),
                ),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  'See all',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.purple,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          decoration: Nx.cardBox(),
          clipBehavior: Clip.antiAlias,
          child: reviews.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    'No reviews yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Nx.muted),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < reviews.length; i++)
                      _review(reviews[i], last: i == reviews.length - 1),
                  ],
                ),
        ),

        // 6. Footer
        const SizedBox(height: 16),
        const Text(
          'Reviews are anonymous. Phone number and full plate number are '
          'only shared after the driver accepts your booking.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: Nx.muted, height: 1.5),
        ),
      ],
    );
  }

  Widget _pill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Nx.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 12, color: Nx.muted)),
        ],
      ),
    );
  }

  Widget _row(
    String label,
    String value, {
    bool muted = false,
    bool last = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: Nx.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: Nx.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: muted ? FontWeight.w500 : FontWeight.w600,
                color: muted ? Nx.muted : Nx.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _review(Map r, {required bool last}) {
    final t = DateTime.tryParse(r['created_at']?.toString() ?? '');
    final tags = (r['tags'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final comment = r['comment']?.toString().trim() ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: Nx.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Passenger${t != null ? ' · ${_ago(t)}' : ''}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Nx.subtle,
                ),
              ),
              const Spacer(),
              StarRow(stars: (r['stars'] as num?)?.toInt() ?? 0),
            ],
          ),
          if (comment.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              comment,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF3F3F46),
                height: 1.5,
              ),
            ),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              tags.join(' · '),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Nx.purple,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Opens the public profile of [driverId] (no-op when unknown).
void openDriverProfile(BuildContext context, String? driverId) {
  if (driverId == null || driverId.isEmpty) return;
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => DriverProfileScreen(driverId: driverId)),
  );
}
