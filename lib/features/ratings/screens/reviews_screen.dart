import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../services/rating_service.dart';
import '../widgets/rating_widgets.dart';

/// My ratings & reviews, split "As driver" / "As rider". Anonymous.
/// Pass [userId] to view someone else's reviews (defaults to me).
class ReviewsScreen extends StatefulWidget {
  const ReviewsScreen({super.key, this.userId, this.startAsDriver = true});

  final String? userId;
  final bool startAsDriver;

  @override
  State<ReviewsScreen> createState() => _ReviewsScreenState();
}

class _ReviewsScreenState extends State<ReviewsScreen> {
  final _service = RatingService();

  late bool _asDriver = widget.startAsDriver;
  bool _loading = true;
  final Map<bool, List<Map<String, dynamic>>> _cache = {};

  String get _userId =>
      widget.userId ?? Supabase.instance.client.auth.currentUser!.id;
  List<Map<String, dynamic>> get _reviews => _cache[_asDriver] ?? const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_cache.containsKey(_asDriver)) return;
    setState(() => _loading = true);
    try {
      final rows = await _service.reviews(_userId, asDriver: _asDriver);
      _cache[_asDriver] = rows;
    } catch (_) {
      _cache[_asDriver] = [];
    }
    if (mounted) setState(() => _loading = false);
  }

  void _switch(bool asDriver) {
    if (_asDriver == asDriver) return;
    setState(() => _asDriver = asDriver);
    _load();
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
    final list = _reviews;
    final count = list.length;
    final avg = count == 0
        ? 0.0
        : list
                  .map((r) => (r['stars'] as num).toDouble())
                  .reduce((a, b) => a + b) /
              count;
    final dist = List.generate(
      5,
      (i) => list.where((r) => (r['stars'] as num).toInt() == 5 - i).length,
    );

    final tagCounts = <String, int>{};
    for (final r in list) {
      for (final t in (r['tags'] as List? ?? const [])) {
        tagCounts[t.toString()] = (tagCounts[t.toString()] ?? 0) + 1;
      }
    }
    final topTags = tagCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final withText = list
        .where(
          (r) =>
              (r['comment']?.toString().trim().isNotEmpty ?? false) ||
              (r['tags'] as List? ?? []).isNotEmpty,
        )
        .take(20)
        .toList();

    final top = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(20, top + 14, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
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
                      'Ratings & Reviews',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      _tab('As driver', true),
                      const SizedBox(width: 4),
                      _tab('As passenger', false),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(
                      child: CircularProgressIndicator(color: Nx.purple),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: Nx.cardBox(),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 92,
                              child: Column(
                                children: [
                                  Text(
                                    count == 0 ? '–' : avg.toStringAsFixed(1),
                                    style: const TextStyle(
                                      fontSize: 40,
                                      fontWeight: FontWeight.w800,
                                      color: Nx.ink,
                                      height: 1,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  StarRow(stars: avg.round()),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$count rating${count == 1 ? '' : 's'}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Nx.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: List.generate(5, (i) {
                                  final pct = count == 0
                                      ? 0.0
                                      : dist[i] / count;
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 2.5,
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 10,
                                          child: Text(
                                            '${5 - i}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Nx.subtle,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(
                                          Icons.star_rounded,
                                          size: 12,
                                          color: Color(0xFFF59E0B),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            child: LinearProgressIndicator(
                                              value: pct,
                                              minHeight: 8,
                                              backgroundColor: const Color(
                                                0xFFF4F4F5,
                                              ),
                                              color: const Color(0xFFF59E0B),
                                            ),
                                          ),
                                        ),
                                        SizedBox(
                                          width: 36,
                                          child: Text(
                                            '${(pct * 100).round()}%',
                                            textAlign: TextAlign.right,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Nx.subtle,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (topTags.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const NxSectionTitle('What students say'),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: topTags
                              .take(6)
                              .map(
                                (e) => Container(
                                  height: 34,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Nx.purpleSoft,
                                    borderRadius: BorderRadius.circular(17),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        e.key,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Nx.purpleDark,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '${e.value}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: Nx.purple,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const NxSectionTitle('Recent reviews'),
                      const SizedBox(height: 10),
                      if (withText.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: Nx.cardBox(),
                          child: Text(
                            _asDriver
                                ? 'No reviews as a driver yet.'
                                : 'No reviews as a passenger yet.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Nx.muted),
                          ),
                        )
                      else
                        Container(
                          decoration: Nx.cardBox(),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (var i = 0; i < withText.length; i++)
                                _reviewTile(
                                  withText[i],
                                  last: i == withText.length - 1,
                                ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFECECEE)),
                        ),
                        child: const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Nx3d(NxIcons.lock, size: 22),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Reviews are anonymous. Your average shows on your rides after 3 ratings.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Nx.subtle,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tab(String label, bool asDriver) {
    final on = _asDriver == asDriver;
    return Expanded(
      child: Semantics(
        selected: on,
        button: true,
        child: GestureDetector(
          onTap: () => _switch(asDriver),
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: on ? Nx.ink : Nx.onPurpleMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _reviewTile(Map<String, dynamic> r, {required bool last}) {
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
              StarRow(stars: (r['stars'] as num).toInt()),
              const SizedBox(width: 8),
              Text(
                '${_asDriver ? 'UPSI passenger' : 'UPSI driver'}${t != null ? ' · ${_ago(t)}' : ''}',
                style: const TextStyle(fontSize: 12, color: Nx.muted),
              ),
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
