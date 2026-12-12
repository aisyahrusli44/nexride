import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/services/campus_detector.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../rides/screens/find_ride_screen.dart';
import 'weather_intelligence_service.dart';
import 'weather_look.dart';

/// Today's weather for KSAS / KSAJS with "Should I ride?" advice.
class WeatherIntelligenceScreen extends StatefulWidget {
  const WeatherIntelligenceScreen({super.key});

  @override
  State<WeatherIntelligenceScreen> createState() =>
      _WeatherIntelligenceScreenState();
}

class _WeatherIntelligenceScreenState extends State<WeatherIntelligenceScreen> {
  final _service = WeatherIntelligenceService();

  String _campus = 'KSAS';
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  Wx? _preview; // debug only: preview other looks
  bool _pickedCampus = false; // tapped a campus: use its coordinates

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final c = await CampusDetector.detect();
      if (c == 'KSAS' || c == 'KSAJS') _campus = c!;
    } catch (_) {}
    await _load();
  }

  /// [force] skips the 15-minute cache (pull-to-refresh, Try again).
  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = _data.isEmpty;
      _error = null;
    });
    try {
      final d = await _service.getWeatherAdvice(
        campus: _campus,
        force: force,
        useDeviceLocation: !_pickedCampus,
      );
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error =
            'Could not load the weather. Check your internet and try again.';
        _loading = false;
      });
    }
  }

  // ------------------------------------------------------------ data helpers

  List<Map<String, dynamic>> get _hours {
    final h = _data['hourly_forecast'];
    if (h is! List) return const [];
    return h.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  DateTime? _t(Map<String, dynamic> h) =>
      DateTime.tryParse(h['time']?.toString() ?? '');

  /// Highest rain chance in the next [hours] hours.
  int _rainChanceNext(int hours) {
    final now = DateTime.now();
    var best = (_data['rain_chance'] as num?)?.toInt() ?? 0;
    for (final h in _hours) {
      final t = _t(h);
      if (t == null) continue;
      if (t.isBefore(now.subtract(const Duration(hours: 1))) ||
          t.isAfter(now.add(Duration(hours: hours)))) {
        continue;
      }
      final p = (h['precipitation_probability'] as num?)?.toInt() ?? 0;
      if (p > best) best = p;
    }
    return best;
  }

  /// Current look from Google's condition type, isDaytime and uvIndex.
  Wx get _now {
    if (_preview != null) return _preview!;
    return weatherImageFor(
      _data['condition_type']?.toString(),
      _data['is_daytime'] is bool ? _data['is_daytime'] as bool : null,
      _data['uv_index'] as num?,
    );
  }

  String get _label {
    if (_preview != null) return _preview!.label;
    // Google's own wording, e.g. "Light rain showers".
    final g = _data['condition_text']?.toString().trim() ?? '';
    if (g.isNotEmpty) return g[0].toUpperCase() + g.substring(1);
    return _now.label;
  }

  String _hhmm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Morning · Afternoon · Evening · Night for today.
  List<(String, Wx, int?, String, int)> get _glance {
    const parts = [
      ('Morning', 6, 12),
      ('Afternoon', 12, 17),
      ('Evening', 17, 20),
      ('Night', 20, 24),
    ];
    final today = DateTime.now();
    final out = <(String, Wx, int?, String, int)>[];
    for (final (name, from, to) in parts) {
      final hs = _hours.where((h) {
        final t = _t(h);
        return t != null &&
            t.year == today.year &&
            t.month == today.month &&
            t.day == today.day &&
            t.hour >= from &&
            t.hour < to;
      }).toList();
      if (hs.isEmpty) {
        final look = name == 'Night' ? Wx.night : Wx.clear;
        out.add((name, look, null, '-', 0));
        continue;
      }
      final temps = hs
          .map((h) => (h['temperature'] as num?)?.toDouble())
          .whereType<double>()
          .toList();
      final temp = temps.isEmpty
          ? null
          : (temps.reduce((a, b) => a + b) / temps.length).round();
      final rain = hs
          .map((h) => (h['precipitation_probability'] as num?)?.toInt() ?? 0)
          .reduce((a, b) => a > b ? a : b);
      // Each hour through weatherImageFor(); the block shows its worst look.
      var look = Wx.night;
      for (final h in hs) {
        final w = weatherImageFor(
          h['type']?.toString(),
          h['is_day'] is bool ? h['is_day'] as bool : null,
          h['uv'] as num?,
        );
        if (w.severity > look.severity) look = w;
      }
      final text = look.label;
      out.add((name, look, temp, text, rain));
    }
    return out;
  }

  // ------------------------------------------------------------ advice

  (String, String, Color, Color) get _verdict {
    final (title, text) = _now.verdict(_campus);
    final (bg, fg) = _now.verdictColors;
    return (title, text, bg, fg);
  }

  /// Smart tips: a rain warning first when rain is likely soon.
  List<(String, String)> get _tips {
    final base = _baseTips;
    if (!_now.wet && _rainChanceNext(3) >= 60) {
      return [
        (
          'Rain expected, leave earlier',
          'Rain is likely in the next few hours. Book your ride early.',
        ),
        ...base.take(2),
      ];
    }
    return base;
  }

  List<(String, String)> get _baseTips => _now.tips;

  (Color, Color) get _tipTint => _now.tipColors;

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: () => _load(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            _hero(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.only(top: 40),
                      child: Center(
                        child: CircularProgressIndicator(color: Nx.purple),
                      ),
                    )
                  : _error != null && _data.isEmpty
                  ? _errorCard()
                  : _body(),
            ),
            // Data source credit.
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Text(
                'Weather data by Google',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Nx.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hero() {
    final top = MediaQuery.of(context).padding.top;
    final temp = (_data['temperature'] as num?)?.round();
    final observed = DateTime.tryParse(_data['observed_at']?.toString() ?? '');
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      child: SizedBox(
        height: 330,
        child: Stack(
          children: [
            Positioned.fill(child: WxBackground(look: _now)),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x80111114),
                      Color(0x00111114),
                      Color(0x99111114),
                    ],
                    stops: [0, 0.4, 1],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              top: top + 6,
              child: Row(
                children: [
                  Material(
                    color: Colors.white.withValues(alpha: 0.22),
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
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      "Today's weather",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: const Color(0x59111114),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        for (final c in const ['KSAS', 'KSAJS'])
                          Semantics(
                            selected: _campus == c,
                            button: true,
                            child: GestureDetector(
                              onTap: () {
                                if (_campus == c) return;
                                setState(() {
                                  _campus = c;
                                  _pickedCampus = true;
                                });
                                _load();
                              },
                              child: Container(
                                height: 34,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _campus == c
                                      ? Colors.white
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(17),
                                ),
                                child: Text(
                                  c,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _campus == c ? Nx.ink : Colors.white,
                                  ),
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
            Positioned(
              left: 20,
              right: 20,
              bottom: 22,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    temp == null ? '--°' : '$temp°',
                    style: const TextStyle(
                      fontSize: 56,
                      fontWeight: FontWeight.w800,
                      height: 1,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _label,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            'Live · ${_hhmm(observed ?? DateTime.now())} · $_campus',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFFE5E7EB),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final (vTitle, vText, vBg, vFg) = _verdict;
    final (tBg, tFg) = _tipTint;
    final tips = _tips;
    final feels = (_data['feels_like'] as num?)?.round();
    final hum = (_data['humidity'] as num?)?.toInt();
    final wind = (_data['wind_speed'] as num?)?.round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: vBg,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const Nx3d(NxIcons.car, size: 34),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SHOULD I RIDE?',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: vFg.withValues(alpha: 0.8),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      vTitle,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: vFg,
                      ),
                    ),
                    Text(
                      vText,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: vFg.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Expanded(
              child: Text(
                'Weather tips',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
            ),
            Text(
              'for $_label',
              style: const TextStyle(fontSize: 12, color: Nx.muted),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          decoration: Nx.cardBox(),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < tips.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: i == tips.length - 1
                        ? null
                        : const Border(bottom: BorderSide(color: Nx.line)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: tBg,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: tFg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tips[i].$1,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tips[i].$2,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Nx.subtle,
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
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          decoration: Nx.cardBox(),
          child: IntrinsicHeight(
            child: Row(
              children: [
                _stat(feels == null ? '-' : '$feels°', 'Feels like'),
                const VerticalDivider(width: 1, color: Nx.line),
                _stat(hum == null ? '-' : '$hum%', 'Humidity'),
                const VerticalDivider(width: 1, color: Nx.line),
                _stat('${_rainChanceNext(3)}%', 'Rain'),
                const VerticalDivider(width: 1, color: Nx.line),
                _stat(wind == null ? '-' : '$wind km/h', 'Wind'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Your day at a glance',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, g) in _glance.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _glanceTile(g)),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 52,
          child: ElevatedButton.icon(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const FindRideScreen())),
            style: nxPrimaryButton(),
            icon: const Icon(Icons.search_rounded, size: 18),
            label: const Text('Find a ride now'),
          ),
        ),
        if (kDebugMode) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFD4D4D8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'DEMO ONLY · PREVIEW CONDITIONS',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.muted,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final w in [null, ...Wx.values])
                      ChoiceChip(
                        label: Text(w == null ? 'Live' : w.label),
                        selected: _preview == w,
                        onSelected: (_) => setState(() => _preview = w),
                        selectedColor: Nx.purpleSoft,
                        showCheckmark: false,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _stat(String v, String label) => Expanded(
    child: Column(
      children: [
        Text(
          v,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 11, color: Nx.muted)),
      ],
    ),
  );

  Widget _glanceTile((String, Wx, int?, String, int) g) {
    final (name, look, temp, text, rain) = g;
    return Container(
      decoration: Nx.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 74, child: WxBackground(look: look, small: true)),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 6, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Nx.muted,
                  ),
                ),
                Text(
                  temp == null ? '-' : '$temp°',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Nx.ink,
                  ),
                ),
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF3F3F46),
                  ),
                ),
                Text(
                  'Rain $rain%',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Nx.blue,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorCard() => Container(
    padding: const EdgeInsets.all(20),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        const NxIconTile(
          NxIcons.rain,
          background: Nx.blueSoft,
          size: 56,
          iconSize: 40,
          radius: 16,
        ),
        const SizedBox(height: 12),
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: Nx.ink),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => _load(force: true),
          child: const Text('Try again'),
        ),
      ],
    ),
  );
}
