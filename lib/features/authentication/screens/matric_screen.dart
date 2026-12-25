import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../matric.dart';
import 'gender_required_screen.dart';

/// Asked once (Google Sign In): "Your Matric No.". One account per Matric
/// No., and it must match the UPSI email. Home is blocked until it's saved.
class MatricScreen extends StatefulWidget {
  const MatricScreen({super.key});

  @override
  State<MatricScreen> createState() => _MatricScreenState();
}

class _MatricScreenState extends State<MatricScreen> {
  final _form = GlobalKey<FormState>();
  final _matric = TextEditingController();
  bool _saving = false;

  String get _email => Supabase.instance.client.auth.currentUser?.email ?? '';

  @override
  void initState() {
    super.initState();
    _matric.text = matricFromUpsiEmail(_email);
  }

  @override
  void dispose() {
    _matric.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await Supabase.instance.client
          .rpc('set_my_matric', params: {'p_matric': normaliseMatric(_matric.text)});
      if (!mounted) return;
      nxSuccess(context, 'Matric No. Saved.');
      await openHomeAfterSignIn(context);
    } on PostgrestException catch (e) {
      debugPrint('set_my_matric: ${e.message}');
      if (mounted) {
        nxError(context, e.hint == 'nexride_user' ? e.message : 'Could not save. Please try again.');
      }
    } catch (e) {
      debugPrint('set_my_matric: $e');
      if (mounted) nxError(context, 'Could not save. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Nx.page,
        appBar: AppBar(title: const Text('Your Matric No.'), automaticallyImplyLeading: false),
        body: SafeArea(
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'One Last Check',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Nx.ink),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter your Matric No. once. One account per Matric No. It must match your UPSI email.',
                  style: TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.4),
                ),
                const SizedBox(height: 18),
                TextFormField(
                  controller: _matric,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'Matric No.',
                    hintText: 'D20231077777',
                    helperText: _email.isEmpty ? null : 'UPSI email: $_email',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  validator: (v) => validateMatric(v, _email),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  style: nxPrimaryButton(),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Continue'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
