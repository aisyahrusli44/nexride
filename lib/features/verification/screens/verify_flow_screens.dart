import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../rides/widgets/location_picker.dart';
import '../services/verification_service.dart';
import '../widgets/verification_widgets.dart';
import 'verify_status_screen.dart';
import '../../../core/widgets/nx_snackbar.dart';

// ===========================================================================
// 0. Become a Driver (intro)
// ===========================================================================

class VerifyIntroScreen extends StatelessWidget {
  const VerifyIntroScreen({super.key});

  @override
  Widget build(BuildContext context) {
    Widget need(
      String icon,
      Color c,
      Color bg,
      String title,
      String sub, {
      bool last = false,
    }) => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: Nx.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NxIconTile(icon, background: bg),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  sub,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Nx.muted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    Widget step(int n, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Nx.purpleSoft,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$n',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Nx.purple,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13.5, color: Color(0xFF3F3F46)),
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(
            title: 'Become a Driver',
            subtitle: 'Get verified once, then offer rides anytime.',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: Nx.cardBox(),
                    child: const Row(
                      children: [
                        NxIconTile(
                          NxIcons.shield,
                          background: Nx.purpleSoft,
                          size: 56,
                          iconSize: 42,
                          radius: 16,
                        ),
                        SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Driver verification required',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'To keep every ride safe, all drivers must be verified before offering rides to other students.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Nx.subtle,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const NxSectionTitle("What you'll need"),
                  const SizedBox(height: 10),
                  Container(
                    decoration: Nx.cardBox(),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        need(
                          NxIcons.person,
                          Nx.pink,
                          Nx.pinkSoft,
                          'Clear face photo (required)',
                          'A selfie or photo of your face. Admin checks it matches your licence.',
                        ),
                        need(
                          NxIcons.doc,
                          Nx.blue,
                          Nx.blueSoft,
                          'Malaysian driving licence',
                          'Photo of your licence card, or a screenshot from the MyJPJ app, and the expiry date.',
                        ),
                        need(
                          NxIcons.car,
                          Nx.teal,
                          Nx.tealSoft,
                          'Vehicle details',
                          'Plate number, model and colour. A photo of your car is optional. No vehicle documents needed.',
                        ),
                        need(
                          NxIcons.person,
                          Nx.purple,
                          Nx.purpleSoft,
                          'Your UPSI student account',
                          'Already verified through your @siswa.upsi.edu.my email.',
                          last: true,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const NxSectionTitle('How it works'),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: Nx.cardBox(),
                    child: Column(
                      children: [
                        step(
                          1,
                          'Upload your licence and vehicle details (about 3 minutes)',
                        ),
                        step(2, 'NexRide admin reviews your documents'),
                        step(
                          3,
                          'Get the Verified Driver badge and start offering rides',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const VerifyNote(
                    'Your documents are stored privately and only seen by the NexRide admin for verification.',
                    icon: NxIcons.lock,
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NxBottomBar(
        child: ElevatedButton(
          onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => VerifyLicenceScreen(draft: VerificationDraft()),
            ),
          ),
          style: nxPrimaryButton(),
          child: const Text('Start verification'),
        ),
      ),
    );
  }
}

// ===========================================================================
// 1. Licence
// ===========================================================================

class VerifyLicenceScreen extends StatefulWidget {
  const VerifyLicenceScreen({super.key, required this.draft});

  final VerificationDraft draft;

  @override
  State<VerifyLicenceScreen> createState() => _VerifyLicenceScreenState();
}

class _VerifyLicenceScreenState extends State<VerifyLicenceScreen> {
  VerificationDraft get d => widget.draft;

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate:
          d.licenceExpiry ?? DateTime(now.year + 2, now.month, now.day),
      firstDate: now,
      lastDate: DateTime(now.year + 15),
      helpText: 'Licence Expiry Date',
    );
    if (picked != null) setState(() => d.licenceExpiry = picked);
  }

  void _continue() {
    String? error;
    if (d.facePhotoUrl == null) {
      error = 'Add a clear face photo first.';
    } else if (d.licenceFront == null) {
      error = 'Upload a photo of the front of your licence.';
    } else if (d.licenceExpiry == null) {
      error = 'Choose your licence expiry date.';
    } else if (!d.licenceExpiry!.isAfter(DateTime.now())) {
      error = 'Your licence has expired.';
    }
    if (error != null) {
      showAppSnack(context, error, success: false);
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => VerifyVehicleScreen(draft: d)));
  }

  @override
  Widget build(BuildContext context) {
    final e = d.licenceExpiry;
    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const VerifyStepHeader(step: 1),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FacePhotoCard(
                    url: d.facePhotoUrl,
                    onUploaded: (url) => setState(() => d.facePhotoUrl = url),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Nx.cardBox(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Driving licence',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Make sure all text and your photo are clear.',
                          style: TextStyle(fontSize: 12.5, color: Nx.muted),
                        ),
                        const SizedBox(height: 14),
                        UploadTile(
                          title: 'Licence (front)',
                          hint: 'JPG or PNG · max 5 MB',
                          doc: d.licenceFront,
                          onPicked: (doc) =>
                              setState(() => d.licenceFront = doc),
                        ),
                        const SizedBox(height: 14),
                        UploadTile(
                          title: 'Licence (back) or MyJPJ screenshot',
                          hint: 'JPG or PNG · max 5 MB',
                          doc: d.licenceBack,
                          onPicked: (doc) =>
                              setState(() => d.licenceBack = doc),
                        ),
                        const SizedBox(height: 14),

                        const Text(
                          'Licence Class',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF3F3F46),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: _classButton('D', 'Class D · Manual'),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _classButton('DA', 'Class DA · Auto'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Licence Expiry Date',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF3F3F46),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Material(
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(
                              color: Nx.border,
                              width: 1.5,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: _pickExpiry,
                            child: SizedBox(
                              height: 50,
                              child: Row(
                                children: [
                                  const SizedBox(width: 14),
                                  const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 18,
                                    color: Nx.muted,
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    e == null
                                        ? 'DD / MM / YYYY'
                                        : '${e.day.toString().padLeft(2, '0')} / ${e.month.toString().padLeft(2, '0')} / ${e.year}',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      color: e == null ? Nx.faint : Nx.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const VerifyNote(
                    'Your licence must be valid and not expired. The name on it must match your UPSI profile. We remind you 30 days before it expires, and pause offering rides on the expiry date.',
                    amber: true,
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NxBottomBar(
        child: ElevatedButton(
          // Disabled until the face photo is uploaded.
          onPressed: d.facePhotoUrl == null ? null : _continue,
          style: nxPrimaryButton(),
          child: const Text('Continue'),
        ),
      ),
    );
  }

  Widget _classButton(String value, String label) {
    final on = d.licenceClass == value;
    return Material(
      color: on ? Nx.purpleSoft : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: on ? Nx.purple : Nx.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => d.licenceClass = value),
        child: SizedBox(
          height: 46,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: on ? Nx.purpleDark : const Color(0xFF3F3F46),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// 2. Vehicle
// ===========================================================================

class VerifyVehicleScreen extends StatefulWidget {
  const VerifyVehicleScreen({super.key, required this.draft});

  final VerificationDraft draft;

  @override
  State<VerifyVehicleScreen> createState() => _VerifyVehicleScreenState();
}

class _VerifyVehicleScreenState extends State<VerifyVehicleScreen> {
  VerificationDraft get d => widget.draft;
  late final _plate = TextEditingController(text: d.plate);
  late final _model = TextEditingController(text: d.model);
  late final _colour = TextEditingController(text: d.colour);

  @override
  void dispose() {
    _plate.dispose();
    _model.dispose();
    _colour.dispose();
    super.dispose();
  }

  void _save() {
    d.plate = nxPlate(_plate.text);
    d.model = nxCar(_model.text);
    d.colour = nxCar(_colour.text);
  }

  void _continue() {
    _save();
    String? error;
    if (d.plate.length < 3) {
      error = 'Enter your plate number.';
    } else if (d.colour.length < 3) {
      error = 'Enter the colour.';
    } else if (d.vehicleOwner == null) {
      error = 'Choose who owns this car.';
    } else if (d.vehicleDoc == null) {
      error = "Upload the car's grant (geran).";
    } else if (d.roadTaxExpiry == null) {
      error = 'Choose your Road Tax Expiry date.';
    } else if (!d.roadTaxExpiry!.isAfter(DateTime.now())) {
      error = 'Your Road Tax has expired. Renew it first.';
    }
    if (error != null) {
      showAppSnack(context, error, success: false);
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => VerifyReviewScreen(draft: d)));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) => _save(),
      child: Scaffold(
        backgroundColor: Nx.page,
        body: ListView(
          padding: EdgeInsets.zero,
          children: [
            const VerifyStepHeader(step: 2),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: Nx.cardBox(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Your vehicle',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Passengers use this to recognise your car at pickup.',
                            style: TextStyle(fontSize: 12.5, color: Nx.muted),
                          ),
                          const SizedBox(height: 14),
                          VerifyField(
                            label: 'Plate number',
                            controller: _plate,
                            hint: 'e.g. ABC 1234',
                            icon: Icons.directions_car_outlined,
                            caps: TextCapitalization.characters,
                          ),
                          const SizedBox(height: 14),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: VerifyField(
                                  label: 'Make and model',
                                  controller: _model,
                                  hint: 'e.g. Perodua Myvi',
                                  caps: TextCapitalization.words,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: VerifyField(
                                  label: 'Colour',
                                  controller: _colour,
                                  hint: 'e.g. White',
                                  caps: TextCapitalization.words,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Passenger seats',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF3F3F46),
                                      ),
                                    ),
                                    Text(
                                      'Not counting the driver',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Nx.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              NxStepper(
                                value: '${d.seats}',
                                minusLabel: 'Fewer seats',
                                plusLabel: 'More seats',
                                onMinus: d.seats > 1
                                    ? () => setState(() => d.seats--)
                                    : null,
                                onPlus: d.seats < 6
                                    ? () => setState(() => d.seats++)
                                    : null,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _ownerCard(),
                    const SizedBox(height: 14),
                    _grantCard(),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: Nx.cardBox(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: 'Photo of your car '),
                                TextSpan(
                                  text: '(optional)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w500,
                                    color: Nx.muted,
                                  ),
                                ),
                              ],
                            ),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Helps passengers find your car at pickup.',
                            style: TextStyle(fontSize: 12.5, color: Nx.muted),
                          ),
                          const SizedBox(height: 12),
                          UploadTile(
                            title: 'Upload a photo of your car',
                            hint:
                                'Show the plate clearly · JPG or PNG · max 5 MB',
                            doc: d.carPhoto,
                            onPicked: (doc) => setState(() => d.carPhoto = doc),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    const VerifyNote(
                      "Using your parent's car? That's fine. Just pick who owns it and upload the car's grant.",
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: NxBottomBar(
          child: ElevatedButton(
            onPressed: _continue,
            style: nxPrimaryButton(),
            child: const Text('Continue'),
          ),
        ),
      ),
    );
  }

  Widget _cardTitle(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: Nx.ink,
        ),
      ),
      const SizedBox(height: 3),
      Text(subtitle, style: const TextStyle(fontSize: 12.5, color: Nx.muted)),
    ],
  );

  /// "Who owns this car?": Me / Parent / Sibling / Other family (required).
  Widget _ownerCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle(
            'Who owns this car?',
            'The name on the grant can be a family member.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in kVehicleOwners.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: d.vehicleOwner == e.key,
                  onSelected: (_) => setState(() => d.vehicleOwner = e.key),
                  showCheckmark: false,
                  backgroundColor: Colors.white,
                  selectedColor: Nx.purpleSoft,
                  side: BorderSide(
                    color: d.vehicleOwner == e.key ? Nx.purple : Nx.border,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  labelStyle: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: d.vehicleOwner == e.key
                        ? Nx.purpleDark
                        : const Color(0xFF3F3F46),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Vehicle grant (geran): photo or PDF, max 5 MB (required).
  Widget _grantCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle(
            'Vehicle grant (geran)',
            'Admin checks the plate and model match. Only admins can see it.',
          ),
          const SizedBox(height: 12),
          UploadTile(
            title: 'Upload the grant',
            hint: 'Photo or PDF · max 5 MB',
            doc: d.vehicleDoc,
            allowPdf: true,
            onPicked: (doc) => setState(() => d.vehicleDoc = doc),
          ),
          const SizedBox(height: 14),
          const Text(
            'Road Tax Expiry',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF3F3F46)),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: d.roadTaxExpiry ?? DateTime(now.year + 1, now.month, now.day),
                firstDate: now,
                lastDate: DateTime(now.year + 3),
                helpText: 'Road Tax Expiry',
              );
              if (picked != null) setState(() => d.roadTaxExpiry = picked);
            },
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            label: Text(
              d.roadTaxExpiry == null
                  ? 'Choose Date'
                  : '${d.roadTaxExpiry!.day}/${d.roadTaxExpiry!.month}/${d.roadTaxExpiry!.year}',
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: Nx.ink,
              side: const BorderSide(color: Nx.border, width: 1.5),
              minimumSize: const Size.fromHeight(50),
              alignment: Alignment.centerLeft,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'We remind you 30 days before it expires. Driving pauses on the expiry date until you upload new documents.',
            style: TextStyle(fontSize: 12, color: Nx.muted),
          ),
        ],
      ),
    );
  }
}

// ===========================================================================
// 3. Review & submit
// ===========================================================================

class VerifyReviewScreen extends StatefulWidget {
  const VerifyReviewScreen({super.key, required this.draft});

  final VerificationDraft draft;

  @override
  State<VerifyReviewScreen> createState() => _VerifyReviewScreenState();
}

class _VerifyReviewScreenState extends State<VerifyReviewScreen> {
  VerificationDraft get d => widget.draft;
  late final _note = TextEditingController(text: d.note);
  bool _agree = false;
  bool _sending = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_agree || _sending) return;
    d.note = nxSentence(_note.text);
    setState(() => _sending = true);
    try {
      await VerificationService().submit(d);
      if (!mounted) return;
      showAppSnack(context, 'Documents uploaded successfully.');
      // Clear the 3 steps and show the status screen.
      Navigator.of(context).popUntil((r) => r.isFirst);
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const VerifyStatusScreen()));
    } catch (e) {
      if (!mounted) return;
      // Our own checks (ArgumentError) already read well; show them as-is.
      debugPrint('Submit verification failed: $e');
      final msg = e is ArgumentError
          ? '${e.message}'
          : 'Could not submit. Please try again.';
      showAppSnack(context, msg, success: false);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _date(DateTime? e) {
    if (e == null) return '-';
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
    return '${e.day} ${m[e.month - 1]} ${e.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const VerifyStepHeader(step: 3),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _summary(
                    icon: NxIcons.doc,
                    color: Nx.blue,
                    bg: Nx.blueSoft,
                    title: 'Driving licence',
                    onEdit: () => Navigator.of(context)
                      ..pop()
                      ..pop(),
                    rows: [
                      (
                        'Face photo',
                        d.facePhotoUrl == null
                            ? 'Missing'
                            : 'Uploaded · face clear',
                      ),
                      ('Class', d.classLabel),
                      ('Expiry date', _date(d.licenceExpiry)),
                      (
                        'Documents',
                        '${d.licenceFiles} file${d.licenceFiles == 1 ? '' : 's'} uploaded',
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _summary(
                    icon: NxIcons.car,
                    color: Nx.teal,
                    bg: Nx.tealSoft,
                    title: 'Vehicle',
                    onEdit: () => Navigator.of(context).pop(),
                    rows: [
                      ('Plate number', d.plate),
                      ('Vehicle', '${d.model} · ${d.colour}'),
                      ('Passenger seats', '${d.seats}'),
                      ('Owner', d.ownerLabel),
                      (
                        'Geran / MyJPJ',
                        d.vehicleDoc == null ? 'Missing' : '1 file uploaded',
                      ),
                      (
                        'Car photo',
                        d.carPhoto == null ? 'Not added (optional)' : '1 photo',
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Nx.cardBox(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Note to admin (optional)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF3F3F46),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _note,
                          textCapitalization: TextCapitalization.sentences,
                          maxLines: 2,
                          maxLength: 300,
                          decoration: InputDecoration(
                            hintText:
                                'e.g. Anything else the admin should know',
                            counterText: '',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: Nx.border,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: _agree ? Nx.purple : Nx.border,
                        width: 1.5,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setState(() => _agree = !_agree),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: _agree ? Nx.purple : Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: _agree
                                    ? null
                                    : Border.all(color: Nx.faint, width: 2),
                              ),
                              child: _agree
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 15,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Text(
                                "I confirm these details are mine and true. I will follow NexRide's safe driving rules.",
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF3F3F46),
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NxBottomBar(
        child: ElevatedButton(
          onPressed: _agree && !_sending ? _submit : null,
          style: nxPrimaryButton(),
          child: _sending
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Submit for verification'),
        ),
      ),
    );
  }

  Widget _summary({
    required String icon,
    required Color color,
    required Color bg,
    required String title,
    required VoidCallback onEdit,
    required List<(String, String)> rows,
  }) => Container(
    padding: const EdgeInsets.all(16),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        Row(
          children: [
            NxIconTile(icon, background: bg, size: 36, iconSize: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
            ),
            TextButton(
              onPressed: onEdit,
              style: TextButton.styleFrom(
                foregroundColor: Nx.purple,
                minimumSize: const Size(0, 32),
              ),
              child: const Text(
                'Edit',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Text(
                  r.$1,
                  style: const TextStyle(fontSize: 13.5, color: Nx.muted),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    r.$2,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Nx.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
