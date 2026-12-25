import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../terms.dart';
import 'gender_required_screen.dart';
import 'login_screen.dart';

/// The 6 Terms & Conditions, shown before Home when the user has never
/// accepted them (first Google Sign In) or app_settings has a newer version.
/// Back does nothing; the only ways on are Accept or Log out.
class TermsScreen extends StatefulWidget {
  const TermsScreen({super.key});

  @override
  State<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends State<TermsScreen> {
  Set<int> _ticked = {};
  bool _error = false;
  bool _saving = false;
  String _version = kTermsFallbackVersion;

  @override
  void initState() {
    super.initState();
    TermsService.currentVersion().then((v) {
      if (mounted) setState(() => _version = v);
    });
  }

  Future<void> _accept() async {
    if (_saving) return;
    if (_ticked.length < kTerms.length) {
      setState(() => _error = true);
      nxError(context, 'Please tick all 7 Rules to continue.');
      return;
    }
    setState(() => _saving = true);
    try {
      await TermsService.accept();
      if (!mounted) return;
      nxSuccess(context, 'Terms & Conditions Accepted.');
      await openHomeAfterSignIn(context); // next: Complete Your Profile / Home
    } catch (e) {
      debugPrint('Accept Terms failed: $e');
      if (mounted) {
        nxError(context, 'Could not save. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logout() async {
    await PushService.instance.unregister();
    await Supabase.instance.client.auth.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Nx.page,
          body: ListView(
            padding: EdgeInsets.zero,
            children: [
              const NxPageHeader(
                title: 'Terms & Conditions',
                subtitle:
                    'Read and accept the NexRide Rules before you continue.',
                showBack: false,
              ),
              Transform.translate(
                offset: const Offset(0, -22),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TermsChecklist(
                        ticked: _ticked,
                        error: _error,
                        version: _version,
                        errorText:
                            'Please tick all 7 Rules to continue.',
                        onChanged: (t) => setState(() {
                          _ticked = t;
                          _error = false;
                        }),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          style: nxPrimaryButton(),
                          onPressed: _saving ? null : _accept,
                          child: _saving
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Accept and Continue'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Terms v$_version · Your acceptance is saved with the '
                        'date and time.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF52525B),
                          height: 1.5,
                        ),
                      ),
                      TextButton(
                        onPressed: _saving ? null : _logout,
                        style: TextButton.styleFrom(foregroundColor: Nx.subtle),
                        child: const Text('Log out'),
                      ),
                      SizedBox(
                        height: MediaQuery.of(context).padding.bottom + 8,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
