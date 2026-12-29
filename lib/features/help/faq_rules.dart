import 'package:flutter/material.dart';

import '../../core/theme/nexride_ui.dart';

/// Topics a short feature line (with ⓘ) can open in FAQ & Rules.
enum RuleTopic {
  verification,
  fare,
  sharedFare,
  seats,
  safeRide,
  wallet,
  payment,
  eco,
  demand,
  places,
  sos,
  ratings,
  gettingStarted,
  finding,
  joining,
  oneSeat,
}

/// One expandable section: title + bullet lines (exact text).
class RuleSection {
  const RuleSection(this.topic, this.title, this.lines);
  final RuleTopic topic;
  final String title;
  final List<String> lines;
}

const List<RuleSection> kDriverRules = [
  RuleSection(RuleTopic.verification, '1. Driver Verification', [
    'You must be Verified before you can offer rides.',
    "Submit your own Driving Licence and the car's Grant.",
    'The car can be owned by someone else (e.g. a parent). Just choose who owns the car.',
    'Admin will Approve or Reject your application. If rejected, you can resubmit.',
  ]),
  RuleSection(RuleTopic.fare, '2. Fare', [
    'Fare is RM1 per KM, based on the route distance from Google Maps.',
    'KM is rounded to the nearest whole number (e.g. 4.6 KM = 5 KM).',
    'Fare is Fixed. Drivers cannot change the price.',
  ]),
  RuleSection(RuleTopic.sharedFare, '3. Shared Fare', [
    'Each Passenger pays their part of the route plus a RM1 Shared Ride Fee, so every extra Passenger adds RM1 to your earnings.',
    'Example (9 KM): 1 Passenger RM9.00 · 2 Passengers RM5.50 each (you earn RM11.00) · 4 Passengers RM3.50 each (you earn RM14.00).',
  ]),
  RuleSection(RuleTopic.seats, '4. Seats', [
    'Choose the number of Seats each time you offer a ride (1–6).',
    'You can change seats in Edit Ride any time before the trip starts.',
    "Seats cannot be fewer than the Passengers you've already accepted.",
    'When seats are full, no new Passengers can join.',
  ]),
  RuleSection(RuleTopic.safeRide, '5. Safe Ride Rules', [
    'Female Drivers can only take female Passengers.',
    'Male Drivers carrying female Passengers must have more than one female Passenger.',
    'A lone female Passenger\'s request stays Pending. You can accept her when a 2nd female Passenger requests your ride. You can add a seat in Edit Ride.',
    'A male Passenger joining does not count. She still waits for a 2nd female Passenger.',
    'Still no 2nd female Passenger 30 min before pickup: her request is cancelled for free. If she has no other ride, she can choose to continue and Admin is alerted.',
    'Nobody is cancelled at Start Trip. Pending requests are not part of the trip.',
    'With only 1 Seat, only male Passengers can join your ride.',
    'If a female Passenger is Pending and only 1 Seat is left, that seat is reserved for a female Passenger.',
    'If a cancellation leaves you with one female Passenger, you can continue. Admin is alerted automatically for safety.',
    'These rules are applied automatically.',
  ]),
  RuleSection(RuleTopic.wallet, '6. Driver Wallet & Commission', [
    'NexRide charges a 10% Commission for each completed trip.',
    'Commission is deducted from your Driver Wallet.',
    'To Top Up, enter the amount and upload proof of payment. Admin will approve it.',
    'No commission is charged for cancelled trips.',
  ]),
  RuleSection(RuleTopic.payment, '7. Payment', [
    'Passengers pay you directly.',
    "After the trip, you must confirm each Passenger's payment in the app.",
    'Passengers cannot mark themselves as paid.',
  ]),
  RuleSection(RuleTopic.eco, '8. Eco Badge', [
    'Eco Points = Trip KM × Number of Passengers.',
    'Only trips from the Last 30 Days are counted, so your level can go down.',
    'Levels: Eco Starter (25) · Eco Advocate (100) · Eco Champion (250).',
    'More Passengers per trip = more Eco Points.',
  ]),
  RuleSection(RuleTopic.demand, '9. Smart Demand Alert', [
    'Shows how many Passengers requested each route Today.',
    'Low 1–2 · Moderate 3–5 · High 6+ Requests.',
    'Use it to offer rides where Passengers need them most.',
  ]),
  RuleSection(RuleTopic.places, '10. Places', [
    'Places along your route are shown automatically.',
    'You can Add New Place by entering a name and pinning it on the map.',
    'Admin may hide places that are wrong or not suitable.',
  ]),
  RuleSection(RuleTopic.sos, '11. SOS & Safety', [
    'SOS Alerts NexRide Admin Instantly. Admin Will Contact You And Your Emergency Contact. You Can Also Call 999 Or UPSI Security From The SOS Screen.',
    'The SOS page also lists the UPSI Security Office (Pejabat Keselamatan) numbers.',
    'Every SOS is recorded with the full ride details for safety.',
  ]),
  RuleSection(RuleTopic.ratings, '12. Ratings & Reviews', [
    'After each trip, you and your Passengers can rate and review each other.',
    'Each ride can only be rated once.',
    'Keep a good rating so Passengers trust you.',
  ]),
];

const List<RuleSection> kPassengerRules = [
  RuleSection(RuleTopic.gettingStarted, '1. Getting Started', [
    'Adding an Emergency Contact is required before you can use NexRide.',
    'Set your Ride Preferences (gender and Women-Only option) in your Profile. Gender cannot be changed once saved.',
  ]),
  RuleSection(RuleTopic.finding, '2. Finding a Ride', [
    'Search by your Pickup and Destination.',
    'You will also see rides going further along the same route (e.g. searching KHAR → ZUS shows rides going KHAR → PT).',
    'Rides going the opposite direction are not shown.',
  ]),
  RuleSection(RuleTopic.fare, '3. Fare', [
    'Fare is RM1 per KM, based on Google Maps. KM is rounded to the nearest whole number.',
    'Fare is Fixed. Drivers cannot change the price.',
    'You only pay for the part of the route you ride.',
  ]),
  RuleSection(RuleTopic.sharedFare, '4. Shared Fare', [
    'You pay only your part of the route plus a RM1 Shared Ride Fee. The more Passengers share, the less you pay.',
    'Example (9 KM): alone RM9.00 · with 1 other Passenger RM5.50 · with 3 others RM3.50.',
    'Your fare will never be higher than what you saw when you booked. It is locked once the trip starts.',
  ]),
  RuleSection(RuleTopic.safeRide, '5. Safe Ride Rules', [
    'Female Passengers are only matched with female Drivers, or with male Drivers carrying more than one female Passenger.',
    'Requesting a male Driver\'s ride as the only female Passenger: your request stays Pending until another female Passenger requests it.',
    'A male Passenger joining does not count. You still wait for a 2nd female Passenger.',
    'Still no 2nd female Passenger 30 min before pickup: your request is cancelled for free. If there is no other ride, you can choose to continue or cancel.',
    'Female Passengers can\'t join a male Driver\'s ride that has only 1 Seat.',
    'If a female Passenger is Pending and only 1 Seat is left, male Passengers can\'t take that seat.',
    'If you were Confirmed and another Passenger cancels, you can continue. Admin is alerted automatically for safety.',
    'Female Drivers only take female Passengers. Turn on Women-Only in Ride Preferences to see women-only rides.',
    'These rules are applied automatically.',
  ]),
  RuleSection(RuleTopic.joining, '6. Joining & Cancelling', [
    'Send a Request to Join. The Driver will Accept or Reject it.',
    'You can cancel before the trip starts.',
    'Full rides cannot be joined.',
  ]),
  RuleSection(RuleTopic.payment, '7. Payment', [
    'Pay the Driver directly after the trip.',
    'The Driver will confirm your payment in the app.',
  ]),
  RuleSection(RuleTopic.places, '8. Places', [
    "Can't find your place? Use Add New Place: enter a name and pin it on the map.",
    'New places can be used by everyone.',
  ]),
  RuleSection(RuleTopic.sos, '9. SOS & Safety', [
    'SOS Alerts NexRide Admin Instantly. Admin Will Contact You And Your Emergency Contact. You Can Also Call 999 Or UPSI Security From The SOS Screen.',
    'The SOS page also lists the UPSI Security Office (Pejabat Keselamatan) numbers.',
    'Every SOS is recorded with the full ride details for safety.',
  ]),
  RuleSection(RuleTopic.ratings, '10. Ratings & Reviews', [
    'After each trip, rate and review your Driver.',
    'Each ride can only be rated once.',
    'Ratings help other Passengers choose reliable Drivers.',
  ]),
  RuleSection(RuleTopic.oneSeat, '11. One Account, One Seat', [
    'Each Passenger must use their own NexRide account.',
    'Riding with a friend? Ask them to request the same ride from their own account.',
    'This keeps everyone safe, because each person has their own Emergency Contact for SOS.',
  ]),
];

/// Profile → FAQ & Rules: tabs "Driver Rules" and "Passenger Rules" with
/// expandable sections. [driver] picks the tab, [topic] opens and scrolls
/// to that section.
class FaqRulesScreen extends StatefulWidget {
  const FaqRulesScreen({super.key, this.driver = true, this.topic});

  final bool driver;
  final RuleTopic? topic;

  @override
  State<FaqRulesScreen> createState() => _FaqRulesScreenState();
}

class _FaqRulesScreenState extends State<FaqRulesScreen> {
  final _keys = <String, GlobalKey>{};

  GlobalKey _key(bool driver, RuleTopic t) => _keys.putIfAbsent('$driver-${t.name}', GlobalKey.new);

  @override
  void initState() {
    super.initState();
    final t = widget.topic;
    if (t != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _key(widget.driver, t).currentContext;
        if (ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: 0.05);
        }
      });
    }
  }

  Widget _list(bool driver, List<RuleSection> sections) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        for (final s in sections)
          Padding(
            key: _key(driver, s.topic),
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              decoration: Nx.cardBox(),
              clipBehavior: Clip.antiAlias,
              child: Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  initiallyExpanded: widget.driver == driver && widget.topic == s.topic,
                  iconColor: Nx.purple,
                  collapsedIconColor: Nx.muted,
                  title: Text(
                    s.title,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Nx.ink),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in s.lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 7, right: 8),
                              child: Icon(Icons.circle, size: 6, color: Nx.purple),
                            ),
                            Expanded(
                              child: Text(
                                line,
                                style: const TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.45),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.driver ? 0 : 1,
      child: Scaffold(
        backgroundColor: Nx.page,
        appBar: AppBar(
          title: const Text('FAQ & Rules'),
          backgroundColor: Colors.white,
          foregroundColor: Nx.ink,
          elevation: 0,
          bottom: const TabBar(
            labelColor: Nx.purple,
            unselectedLabelColor: Nx.muted,
            indicatorColor: Nx.purple,
            labelStyle: TextStyle(fontWeight: FontWeight.w700),
            tabs: [Tab(text: 'Driver Rules'), Tab(text: 'Passenger Rules')],
          ),
        ),
        body: TabBarView(
          children: [
            _list(true, kDriverRules),
            _list(false, kPassengerRules),
          ],
        ),
      ),
    );
  }
}

/// Short text on a feature + a small ⓘ that opens the matching FAQ & Rules
/// section. e.g. RulesInfo('RM1 / KM · Fixed Price', topic: RuleTopic.fare).
class RulesInfo extends StatelessWidget {
  const RulesInfo(
    this.text, {
    super.key,
    required this.topic,
    this.driver = true,
    this.color = Nx.muted,
    this.fontSize = 12.5,
    this.bold = false,
  });

  final String text;
  final RuleTopic topic;
  final bool driver;
  final Color color;
  final double fontSize;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: fontSize,
              color: color,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'More about $text',
          child: InkResponse(
            radius: 18,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => FaqRulesScreen(driver: driver, topic: topic)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(Icons.info_outline_rounded, size: 16, color: color),
            ),
          ),
        ),
      ],
    );
  }
}
