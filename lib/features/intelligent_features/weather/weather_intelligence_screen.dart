import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/services/campus_detector.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../rides/screens/find_ride_screen.dart';
import 'weather_intelligence_service.dart';

/// Background look. Picked in this order: rain → night → sunset → cloudy → sunny.
enum Wx { sunny, cloudy, rainy, sunset, night }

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

  static bool _rainCode(int c) =>
      (c >= 51 && c <= 67) || (c >= 80 && c <= 82) || (c >= 95 && c <= 99);
  static bool _cloudCode(int c) => c == 2 || c == 3 || c == 45 || c == 48;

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

  static bool _isNight(int hour, int minute) {
    final m = hour * 60 + minute;
    return m >= 19 * 60 + 45 || m < 6 * 60 + 45;
  }

  static bool _isSunset(int hour, int minute) {
    final m = hour * 60 + minute;
    return m >= 18 * 60 + 30 && m < 19 * 60 + 45;
  }

  Wx get _now {
    if (_preview != null) return _preview!;
    final code = (_data['weather_code'] as num?)?.toInt() ?? -1;
    final t = DateTime.now();
    if (_data['is_rainy'] == true) return Wx.rainy;
    if (_isNight(t.hour, t.minute)) return Wx.night;
    if (_isSunset(t.hour, t.minute)) return Wx.sunset;
    if (_cloudCode(code)) return Wx.cloudy;
    return Wx.sunny;
  }

  String get _label {
    if (_preview != null) {
      return const {
        Wx.sunny: 'Sunny',
        Wx.cloudy: 'Cloudy',
        Wx.rainy: 'Light rain',
        Wx.sunset: 'Clear evening',
        Wx.night: 'Clear night',
      }[_preview]!;
    }
    final d = _data['weather_description']?.toString() ?? '';
    final t = DateTime.now();
    if (_now == Wx.night && (d == 'Clear sky' || d == 'Mainly clear')) {
      return 'Clear night';
    }
    if (_now == Wx.sunset && (d == 'Clear sky' || d == 'Mainly clear')) {
      return 'Clear evening';
    }
    if (d == 'Clear sky' || d == 'Mainly clear') {
      return t.hour < 17 ? 'Sunny' : 'Clear';
    }
    // Google's own wording, e.g. "Light rain showers".
    final g = _data['condition_text']?.toString().trim() ?? '';
    if (g.isNotEmpty) return g[0].toUpperCase() + g.substring(1);
    return d.isEmpty ? '-' : d;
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
        out.add((name, name == 'Night' ? Wx.night : Wx.sunny, null, '-', 0));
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
      final codes = hs
          .map((h) => (h['weather_code'] as num?)?.toInt() ?? 0)
          .toList();
      final rainy =
          rain >= 60 || codes.where(_rainCode).length * 2 >= codes.length;
      final cloudy = codes.where(_cloudCode).length * 2 >= codes.length;

      final Wx look;
      final String text;
      if (rainy) {
        look = Wx.rainy;
        text = codes.any((c) => c >= 95) ? 'Storm' : 'Rain';
      } else if (name == 'Night') {
        look = Wx.night;
        text = cloudy ? 'Cloudy' : 'Clear';
      } else if (name == 'Evening') {
        look = Wx.sunset;
        text = cloudy ? 'Cloudy' : 'Clear';
      } else if (cloudy) {
        look = Wx.cloudy;
        text = 'Cloudy';
      } else {
        look = Wx.sunny;
        text = 'Sunny';
      }
      out.add((name, look, temp, text, rain));
    }
    return out;
  }

  // ------------------------------------------------------------ advice

  (String, String, Color, Color) get _verdict => switch (_now) {
    Wx.sunny => (
      'Better to ride today',
      'Very hot outside. Share a ride instead of walking.',
      Nx.amberSoft,
      const Color(0xFF713F12),
    ),
    Wx.cloudy => (
      'Ride recommended later',
      'Rain may start this evening.',
      Nx.blueSoft,
      const Color(0xFF1E3A8A),
    ),
    Wx.rainy => (
      "Don't walk, book a ride",
      'It is raining now at $_campus.',
      Nx.blueSoft,
      const Color(0xFF1E3A8A),
    ),
    Wx.sunset => (
      'Busy evening ahead',
      'Many students travel 5–7 PM. Book early.',
      Nx.orangeSoft,
      const Color(0xFF7C2D12),
    ),
    Wx.night => (
      'Ride safely tonight',
      'Use a verified driver and share your trip.',
      Nx.purpleSoft,
      Nx.purpleDark,
    ),
  };

  /// Smart tips: a rain warning first when rain is likely soon.
  List<(String, String)> get _tips {
    final base = _baseTips;
    if (_now != Wx.rainy && _rainChanceNext(3) >= 60) {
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

  List<(String, String)> get _baseTips => switch (_now) {
    Wx.sunny => const [
      (
        'Stay hydrated',
        'Bring water and a cap if you walk to your pickup point.',
      ),
      (
        'Wait in the shade',
        'Tell your driver you are waiting under a shelter nearby.',
      ),
      (
        'Share instead of walking',
        'Short trips in the midday heat are tiring. Book a ride.',
      ),
    ],
    Wx.cloudy => const [
      ('Bring an umbrella', 'Rain may start later today.'),
      (
        'Plan your ride back early',
        'Book your return trip before 5 PM to avoid the rain rush.',
      ),
      ('Check before you leave', 'Open this page again before heading out.'),
    ],
    Wx.rainy => const [
      (
        'Wait under shelter',
        'Choose a covered pickup point and message your driver the exact spot.',
      ),
      (
        'Allow 10 extra minutes',
        'Roads are slippery and drivers will go slower.',
      ),
      ('Keep your phone dry', 'You will need it to contact your driver.'),
    ],
    Wx.sunset => const [
      (
        'Book 30 minutes early',
        'Evenings are the busiest time between campuses.',
      ),
      (
        'Offer your empty seats',
        'Demand is high now. Drivers can help more students.',
      ),
      (
        'Share your trip after dark',
        'Let your emergency contact follow your ride.',
      ),
    ],
    Wx.night => const [
      (
        'Choose a verified driver',
        'Look for the Verified driver badge before booking.',
      ),
      ('Share your trip', 'Send your trip to your emergency contact.'),
      (
        'Wait in a well-lit area',
        'Pick a bright, busy pickup point like the main gate.',
      ),
    ],
  };

  (Color, Color) get _tipTint => switch (_now) {
    Wx.sunny => (Nx.amberSoft, Nx.amber),
    Wx.cloudy || Wx.rainy => (Nx.blueSoft, Nx.blue),
    Wx.sunset => (Nx.orangeSoft, Nx.orange),
    Wx.night => (Nx.purpleSoft, Nx.purple),
  };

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
            Positioned.fill(child: WxBackground(look: _now, iconSize: 150)),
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
                        label: Text(
                          w == null
                              ? 'Live'
                              : '${w.name[0].toUpperCase()}${w.name.substring(1)}',
                        ),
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
          SizedBox(
            height: 74,
            child: WxBackground(look: look, iconSize: 34, centred: true),
          ),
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

/// Sky colours + big icon for each weather look. Used on the hero and the day tiles.
class WxBackground extends StatelessWidget {
  const WxBackground({
    super.key,
    required this.look,
    this.iconSize = 120,
    this.centred = false,
  });

  final Wx look;
  final double iconSize;
  final bool centred;

  static const _skies = {
    Wx.sunny: [Color(0xFF0EA5E9), Color(0xFF7DD3FC), Color(0xFFFDE68A)],
    Wx.cloudy: [Color(0xFF475569), Color(0xFF94A3B8), Color(0xFFCBD5E1)],
    Wx.rainy: [Color(0xFF1E293B), Color(0xFF334155), Color(0xFF4B6382)],
    Wx.sunset: [Color(0xFF6D28D9), Color(0xFFDB2777), Color(0xFFF97316)],
    Wx.night: [Color(0xFF0B1026), Color(0xFF1E1B4B), Color(0xFF3730A3)],
  };

  static const _icons = {
    Wx.sunny: Icons.wb_sunny_rounded,
    Wx.cloudy: Icons.cloud_rounded,
    Wx.rainy: Icons.thunderstorm_rounded,
    Wx.sunset: Icons.wb_twilight_rounded,
    Wx.night: Icons.nightlight_round,
  };

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      _icons[look],
      size: iconSize,
      color: look == Wx.sunny
          ? const Color(0xFFFDE047)
          : Colors.white.withValues(alpha: centred ? 0.9 : 0.35),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: _skies[look]!,
            ),
          ),
        ),
        // Photo from assets/images/weather/. If it is missing, the sky colour + icon shows instead.
        Image.asset(
          'assets/images/weather/weather_${look.name}.png',
          cacheWidth: centred ? 300 : 1080,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => centred
              ? Center(child: icon)
              : Stack(children: [Positioned(right: -10, top: 70, child: icon)]),
        ),
      ],
    );
  }
}
