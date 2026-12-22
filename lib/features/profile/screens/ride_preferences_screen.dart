import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../safety/emergency_contact.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Gender (locks once saved), women-only defaults, emergency contact.
class RidePreferencesScreen extends StatefulWidget {
  const RidePreferencesScreen({super.key});

  @override
  State<RidePreferencesScreen> createState() => _RidePreferencesScreenState();
}

class _RidePreferencesScreenState extends State<RidePreferencesScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  bool _saving = false;

  String? _gender; // saved value: 'female' | 'male' | null
  String? _pick; // choice before saving
  bool _preferWomen = false;
  bool _offerWomen = false;
  String? _contactName;
  String? _contactPhone;

  String get _me => _supabase.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await _supabase
          .from('profiles')
          .select(
            'gender, prefer_women_only, offer_women_only, emergency_contact_name, emergency_contact_phone',
          )
          .eq('id', _me)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _gender = p?['gender']?.toString();
        _preferWomen = p?['prefer_women_only'] == true;
        _offerWomen = p?['offer_women_only'] == true;
        _contactName = p?['emergency_contact_name']?.toString();
        _contactPhone = p?['emergency_contact_phone']?.toString();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      debugPrint('Load preferences failed: $e');
      _toast('Could not load preferences. Please try again.');
    }
  }

  Future<void> _saveGender() async {
    if (_pick == null || _saving) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Save gender as ${_pick == 'female' ? 'Female' : 'Male'}?'),
        content: const Text("You can't change it after saving."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    try {
      await _supabase
          .from('profiles')
          .update({'gender': _pick, 'gender_locked': true})
          .eq('id', _me);
      await _load();
      _toast('Preferences saved successfully.', success: true);
    } on PostgrestException catch (e) {
      debugPrint('Save gender failed: ${e.message}');
      _toast('Could not save. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _setFlag(
    String column,
    bool value,
    void Function(bool) apply,
  ) async {
    apply(value);
    setState(() {});
    try {
      await _supabase.from('profiles').update({column: value}).eq('id', _me);
      _toast('Preferences saved successfully.', success: true);
    } catch (e) {
      apply(!value);
      if (mounted) setState(() {});
      debugPrint('Could not save: $e');
      _toast('Could not save. Please try again.');
    }
  }

  Future<void> _editContact() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const EmergencyContactScreen()));
    await _load();
  }

  void _toast(String m, {bool success = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: success);
  }

  @override
  Widget build(BuildContext context) {
    final isFemale = _gender == 'female';
    final isMale = _gender == 'male';
    final hasContact = (_contactPhone ?? '').isNotEmpty;

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(
            title: 'Ride Preferences',
            subtitle: 'Your comfort and safety settings.',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _loading
                  ? Container(
                      height: 160,
                      decoration: Nx.cardBox(),
                      alignment: Alignment.center,
                      child: const CircularProgressIndicator(color: Nx.purple),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _aboutCard(),
                        const SizedBox(height: 18),
                        const NxSectionTitle('Women-only Rides'),
                        if (_gender == null) ...[
                          const SizedBox(height: 10),
                          _note(
                            NxIcons.question,
                            'Set your gender as Female above to use women-only rides.',
                          ),
                        ],
                        if (isFemale) ...[
                          const SizedBox(height: 10),
                          _caption('AS A PASSENGER'),
                          _switchTile(
                            icon: NxIcons.woman,
                            title: 'Prefer Women-only Rides',
                            sub:
                                'Show rides by female drivers first, and turn on the filter automatically',
                            value: _preferWomen,
                            onTap: () => _setFlag(
                              'prefer_women_only',
                              !_preferWomen,
                              (v) => _preferWomen = v,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _caption('AS A DRIVER'),
                          _switchTile(
                            icon: NxIcons.steeringPink,
                            title: 'Offer to Women Passengers Only',
                            sub:
                                'Default for rides you offer. You can still change it per ride',
                            value: _offerWomen,
                            onTap: () => _setFlag(
                              'offer_women_only',
                              !_offerWomen,
                              (v) => _offerWomen = v,
                            ),
                          ),
                        ],
                        if (isMale) ...[
                          const SizedBox(height: 10),
                          _note(
                            NxIcons.question,
                            "Women-only rides are for female students, so they won't appear in your search. All other rides are available to you.",
                          ),
                        ],
                        const SizedBox(height: 14),
                        const WomenOnlyNote(
                          text:
                              "Women-only rides are only visible to female students. This is enforced by NexRide's server, not just hidden in the app.",
                        ),
                        const SizedBox(height: 16),
                        const NxSectionTitle('Safety'),
                        const SizedBox(height: 10),
                        Container(
                          decoration: Nx.cardBox(),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              Material(
                                color: Colors.white,
                                child: InkWell(
                                  onTap: _editContact,
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      minHeight: 64,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        const NxIconTile(
                                          NxIcons.phone,
                                          background: Nx.redSoft,
                                          size: 38,
                                          iconSize: 28,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              const Text(
                                                'Emergency contact',
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: Nx.ink,
                                                ),
                                              ),
                                              Text(
                                                hasContact
                                                    ? '${(_contactName ?? '').isEmpty ? 'Contact' : _contactName} · $_contactPhone'
                                                    : 'Not set · tap to add',
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: Nx.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Icon(
                                          Icons.chevron_right,
                                          size: 18,
                                          color: Nx.faint,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// "About you": one card with the gender picker, or the locked gender.
  Widget _aboutCard() => Container(
    decoration: Nx.cardBox(),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.all(14),
          child: Row(
            children: [
              NxIconTile(NxIcons.woman, background: Nx.pinkSoft),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'About you',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Used only for women-only rides',
                      style: TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Nx.line),
        if (_gender == null) _genderPicker() else _genderLocked(),
      ],
    ),
  );

  Widget _genderPicker() => Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text.rich(
          TextSpan(
            children: [
              TextSpan(text: 'Your Gender '),
              TextSpan(
                text: '(Required)',
                style: TextStyle(fontWeight: FontWeight.w500, color: Nx.muted),
              ),
            ],
          ),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Color(0xFF3F3F46),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _genderButton('female', 'Female')),
            const SizedBox(width: 8),
            Expanded(child: _genderButton('male', 'Male')),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Nx.pinkSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(
            children: [
              Nx3d(NxIcons.lock, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  "You can't change it after saving.",
                  style: TextStyle(
                    fontSize: 12,
                    color: Color(0xFF9D174D),
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: _pick == null || _saving ? null : _saveGender,
          style: nxPrimaryButton().copyWith(
            minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
          ),
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Save gender'),
        ),
      ],
    ),
  );

  Widget _genderButton(String value, String label) {
    final on = _pick == value;
    return Material(
      color: on ? const Color(0xFFFDF6FA) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: on ? Nx.pink : Nx.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _pick = value),
        child: SizedBox(
          height: 48,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: on ? const Color(0xFF9D174D) : const Color(0xFF3F3F46),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _genderLocked() => Padding(
    padding: const EdgeInsets.all(14),
    child: Row(
      children: [
        const Expanded(
          child: Text(
            'Gender',
            style: TextStyle(fontSize: 13.5, color: Nx.muted),
          ),
        ),
        Text(
          _gender == 'female' ? 'Female' : 'Male',
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
      ],
    ),
  );

  Widget _switchTile({
    required String icon,
    required String title,
    required String sub,
    required bool value,
    required VoidCallback onTap,
  }) => Material(
    color: value ? const Color(0xFFFDF6FA) : Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: value ? Nx.pink : Nx.border, width: 1.5),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            NxIconTile(icon, background: Nx.pinkSoft),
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
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                  ),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: (_) => onTap(),
              activeThumbColor: Colors.white,
              activeTrackColor: Nx.pink,
            ),
          ],
        ),
      ),
    ),
  );

  /// Small grey label above a switch ("AS A RIDER" / "AS A DRIVER").
  Widget _caption(String text) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 6),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: Nx.muted,
        letterSpacing: 0.7,
      ),
    ),
  );

  Widget _note(String icon, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFECECEE)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Nx3d(icon, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              color: Nx.subtle,
              height: 1.5,
            ),
          ),
        ),
      ],
    ),
  );
}
