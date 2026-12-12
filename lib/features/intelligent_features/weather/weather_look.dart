import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';

/// One weather look = one background photo in assets/images/weather/.
enum Wx {
  sunny,
  clear,
  cloudy,
  windy,
  haze,
  fog,
  drizzle,
  rain,
  heavy,
  storm,
  night;

  String get asset => 'assets/images/weather/wx_$name.jpg';

  /// Short name, e.g. for the day tiles.
  String get label => switch (this) {
    Wx.sunny => 'Sunny',
    Wx.clear => 'Clear',
    Wx.cloudy => 'Cloudy',
    Wx.windy => 'Windy',
    Wx.haze => 'Haze',
    Wx.fog => 'Foggy',
    Wx.drizzle => 'Drizzle',
    Wx.rain => 'Light rain',
    Wx.heavy => 'Heavy rain',
    Wx.storm => 'Thunderstorm',
    Wx.night => 'Night',
  };

  bool get wet =>
      this == Wx.drizzle ||
      this == Wx.rain ||
      this == Wx.heavy ||
      this == Wx.storm;

  /// Higher = worse. Used to pick one look for a block of hours.
  int get severity => switch (this) {
    Wx.storm => 10,
    Wx.heavy => 9,
    Wx.rain => 8,
    Wx.drizzle => 7,
    Wx.fog => 6,
    Wx.haze => 5,
    Wx.windy => 4,
    Wx.cloudy => 3,
    Wx.clear => 2,
    Wx.sunny => 1,
    Wx.night => 0,
  };

  /// "Should I ride?" title and text. [campus] = KSAS / KSAJS.
  (String, String) verdict(String campus) => switch (this) {
    Wx.sunny => (
      'Better to ride today',
      'Very hot outside. Share a ride instead of walking.',
    ),
    Wx.clear => (
      'Clear skies today',
      'Good weather for rides between campuses.',
    ),
    Wx.cloudy => ('Ride recommended later', 'Rain may start this evening.'),
    Wx.windy => ('Ride with care', 'Strong wind around campus.'),
    Wx.haze => ("Ride, don't walk", 'Haze is bad for your lungs.'),
    Wx.fog => ('Leave a bit earlier', 'Low visibility on the roads.'),
    Wx.drizzle => ('Ride recommended', 'Light rain on and off at $campus.'),
    Wx.rain => ("Don't walk, book a ride", 'It is raining now at $campus.'),
    Wx.heavy => (
      'Stay dry, book a ride',
      'Heavy rain at $campus. Expect delays.',
    ),
    Wx.storm => (
      'Stay indoors for now',
      'Thunderstorm at $campus. Wait inside.',
    ),
    Wx.night => (
      'Ride safely tonight',
      'Use a verified driver and share your trip.',
    ),
  };

  /// Background and text colour of the "Should I ride?" card.
  (Color, Color) get verdictColors => switch (this) {
    Wx.sunny => (Nx.amberSoft, const Color(0xFF713F12)),
    Wx.clear => (Nx.greenSoft, const Color(0xFF14532D)),
    Wx.haze || Wx.fog || Wx.windy => (Nx.orangeSoft, const Color(0xFF7C2D12)),
    Wx.storm => (Nx.redSoft, const Color(0xFF7F1D1D)),
    Wx.night => (Nx.purpleSoft, Nx.purpleDark),
    _ => (Nx.blueSoft, const Color(0xFF1E3A8A)),
  };

  /// Number circles of the tips.
  (Color, Color) get tipColors => switch (this) {
    Wx.sunny => (Nx.amberSoft, Nx.amber),
    Wx.clear => (Nx.greenSoft, Nx.green),
    Wx.haze || Wx.fog || Wx.windy => (Nx.orangeSoft, Nx.orange),
    Wx.storm => (Nx.redSoft, Nx.red),
    Wx.night => (Nx.purpleSoft, Nx.purple),
    _ => (Nx.blueSoft, Nx.blue),
  };

  /// Three tips: title + one-line explanation.
  List<(String, String)> get tips => switch (this) {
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
    Wx.clear => const [
      (
        'Great time to travel',
        'Clear roads and good visibility between campuses.',
      ),
      (
        'Use sunscreen if walking',
        'The sun can still be strong on the walk to your pickup.',
      ),
      (
        'Offer your empty seats',
        'Drivers, good weather is a great time to share a ride.',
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
    Wx.windy => const [
      (
        'Hold on to loose items',
        'Keep umbrellas, papers and bags close while you wait.',
      ),
      (
        'Watch for fallen branches',
        'Drivers, look out for branches on campus roads.',
      ),
      (
        'Wait in a sheltered spot',
        'Pick a pickup point behind a wall or building.',
      ),
    ],
    Wx.haze => const [
      ('Wear a mask outside', 'Haze can hurt your lungs, even on short walks.'),
      (
        'Ride instead of walking',
        'Spend less time outdoors. Book a ride to your class.',
      ),
      (
        'Drivers, keep windows up',
        'Use the air-con on recirculate to keep the haze out.',
      ),
    ],
    Wx.fog => const [
      (
        'Drivers, use your lights',
        'Turn on your headlights so others can see you.',
      ),
      ('Allow extra time', 'Drivers will go slower when it is hard to see.'),
      (
        'Wait where drivers can see you',
        'Stand in a bright, open spot at your pickup point.',
      ),
    ],
    Wx.drizzle => const [
      ('Carry an umbrella', 'Light rain may come and go all day.'),
      (
        'Wait under shelter',
        'Choose a covered pickup point and tell your driver.',
      ),
      ('Roads may be slippery', 'Drivers, brake earlier and drive gently.'),
    ],
    Wx.rain => const [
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
    Wx.heavy => const [
      (
        'Avoid walking now',
        'Heavy rain soaks you in minutes. Book a ride instead.',
      ),
      ('Expect delays', 'Drivers will be slower and roads may flood.'),
      ('Drivers, slow down', 'Keep a safe distance and watch for puddles.'),
    ],
    Wx.storm => const [
      ('Stay indoors', 'Wait inside a building until the storm passes.'),
      (
        'Avoid open areas and trees',
        'Lightning is dangerous in open fields and under trees.',
      ),
      (
        'Delay non-urgent trips',
        'Book your ride for after the storm if you can.',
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
}

/// Night by the clock (Malaysia): after 7:45 PM or before 6:45 AM.
bool wxNightByClock(DateTime t) {
  final m = t.hour * 60 + t.minute;
  return m >= 19 * 60 + 45 || m < 6 * 60 + 45;
}

/// THE mapping from Google Weather to a background photo. Used everywhere.
/// [type] = weatherCondition.type, [isDaytime] = isDaytime, [uvIndex] = uvIndex.
/// Checked in this order: storm, heavy rain, rain, drizzle, fog, haze,
/// windy, night, sunny, clear, cloudy.
Wx weatherImageFor(String? type, bool? isDaytime, num? uvIndex) {
  final t = (type ?? '').toUpperCase();

  if (t.contains('THUNDER')) return Wx.storm;
  if (const {
    'HEAVY_RAIN',
    'HEAVY_RAIN_SHOWERS',
    'MODERATE_TO_HEAVY_RAIN',
    'RAIN_PERIODICALLY_HEAVY',
  }.contains(t)) {
    return Wx.heavy;
  }
  if (const {
    'LIGHT_RAIN',
    'RAIN',
    'RAIN_SHOWERS',
    'LIGHT_TO_MODERATE_RAIN',
    'WIND_AND_RAIN',
  }.contains(t)) {
    return Wx.rain;
  }
  if (const {
    'LIGHT_RAIN_SHOWERS',
    'CHANCE_OF_SHOWERS',
    'SCATTERED_SHOWERS',
  }.contains(t)) {
    return Wx.drizzle;
  }
  if (t.contains('FOG') || t.contains('MIST')) return Wx.fog;
  if (t.contains('HAZE') || t.contains('SMOKE') || t.contains('DUST')) {
    return Wx.haze;
  }
  if (t == 'WINDY') return Wx.windy;

  final night = isDaytime == null ? wxNightByClock(DateTime.now()) : !isDaytime;
  if (night) return Wx.night;

  if (t == 'CLEAR') {
    return (uvIndex ?? 0) >= 6 ? Wx.sunny : Wx.clear;
  }
  if (t == 'MOSTLY_CLEAR' || t == 'PARTLY_CLOUDY') return Wx.clear;
  if (t == 'MOSTLY_CLOUDY' || t == 'CLOUDY') return Wx.cloudy;
  return Wx.cloudy; // unknown
}

/// Background photo, always BoxFit.cover. The container decides the size.
class WxBackground extends StatelessWidget {
  const WxBackground({super.key, required this.look, this.small = false});

  final Wx look;

  /// Day tiles: decode a smaller copy.
  final bool small;

  @override
  Widget build(BuildContext context) => Image.asset(
    look.asset,
    fit: BoxFit.cover,
    // Hero uses the full photo (precached on Home); tiles decode smaller.
    cacheWidth: small ? 300 : null,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => const ColoredBox(color: Nx.weatherCard),
  );
}

/// Home weather card text (title, subtitle) for each look.
extension WxHomeCard on Wx {
  /// Short so "temp° · title" fits 2 lines and the subtitle 1 line.
  (String, String) homeText(String campus) => switch (this) {
    Wx.sunny => ('Hot and sunny', "Share a ride, don't walk."),
    Wx.clear => ('Clear skies', 'Good time to ride.'),
    Wx.cloudy => ('Rain likely later', 'Book your ride back early.'),
    Wx.windy => ('Windy on campus', 'Wait somewhere sheltered.'),
    Wx.haze => ('Hazy air', "Ride, don't walk. Wear a mask."),
    Wx.fog => ('Foggy roads', 'Leave a bit earlier.'),
    Wx.drizzle => ('Light rain on and off', 'Bring an umbrella.'),
    Wx.rain => ('Raining at $campus', 'Wait under shelter.'),
    Wx.heavy => ('Heavy rain at $campus', 'Expect delays. Stay dry.'),
    Wx.storm => ('Thunderstorm now', 'Stay indoors.'),
    Wx.night => ('Clear night', 'Use a verified driver.'),
  };

  /// Light-blue (#93C5FD) line icon (SVG) for the Home card.
  String get lineIcon => switch (this) {
    Wx.sunny || Wx.clear => kWxIconSun,
    Wx.cloudy => kWxIconCloud,
    Wx.windy => kWxIconWind,
    Wx.haze || Wx.fog => kWxIconFog,
    Wx.drizzle || Wx.rain || Wx.heavy => kWxIconRain,
    Wx.storm => kWxIconStorm,
    Wx.night => kWxIconMoon,
  };
}

const _wxStroke =
    'fill="none" stroke="#93C5FD" stroke-width="1.6" '
    'stroke-linecap="round" stroke-linejoin="round"';

const _wxCloudPath =
    'M7 17h10a4 4 0 0 0 .6-7.96A5.5 5.5 0 0 0 6.9 9.6 3.75 3.75 0 0 0 7 17z';

const kWxIconSun =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<circle cx="12" cy="12" r="4"/>'
    '<path d="M12 2.5v2M12 19.5v2M4.6 4.6l1.4 1.4M18 18l1.4 1.4M2.5 12h2M19.5 12h2M4.6 19.4L6 18M18 6l1.4-1.4"/>'
    '</g></svg>';

const kWxIconCloud =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<path d="$_wxCloudPath"/></g></svg>';

const kWxIconRain =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<path d="M7 14h10a4 4 0 0 0 .6-7.96A5.5 5.5 0 0 0 6.9 6.6 3.75 3.75 0 0 0 7 14z"/>'
    '<path d="M8 17l-1 3M12 17l-1 3M16 17l-1 3"/></g></svg>';

const kWxIconStorm =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<path d="M7 14h10a4 4 0 0 0 .6-7.96A5.5 5.5 0 0 0 6.9 6.6 3.75 3.75 0 0 0 7 14z"/>'
    '<path d="M12.5 15l-2 3.5h3l-2 3.5"/></g></svg>';

const kWxIconWind =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<path d="M3 9h11a2.5 2.5 0 1 0-2.5-2.5"/>'
    '<path d="M3 13h15a2.5 2.5 0 1 1-2.5 2.5"/>'
    '<path d="M3 17h7"/></g></svg>';

const kWxIconFog =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<path d="M7 12h10a3.5 3.5 0 0 0 .5-6.96A5 5 0 0 0 7.4 5.2 3.4 3.4 0 0 0 7 12z"/>'
    '<path d="M4 15.5h16M6 18.5h12M8 21.5h8"/></g></svg>';

const kWxIconMoon =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $_wxStroke>'
    '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/></g></svg>';
