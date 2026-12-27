import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/route_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// "Add New Place" (Places Around The Route): a name and a pin on the map.
/// Saved to campus_locations and shown to everyone at once (no approval).
/// Pops with the new place's id when it was saved.
class AddPlaceScreen extends StatefulWidget {
  const AddPlaceScreen({super.key, this.route = const []});

  /// The Driver's route, drawn on the map so the place is easy to find.
  final List<LatLng> route;

  @override
  State<AddPlaceScreen> createState() => _AddPlaceScreenState();
}

class _AddPlaceScreenState extends State<AddPlaceScreen> {
  // UPSI KSAS, Tanjong Malim, when there is no route.
  static const _upsi = LatLng(3.7206, 101.5249);

  final _name = TextEditingController();
  LatLng? _pin;
  bool _saving = false;

  LatLng get _start {
    final r = widget.route;
    if (r.isEmpty) return _upsi;
    return r[r.length ~/ 2];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      nxError(context, 'Enter the Place Name.');
      return;
    }
    if (_pin == null) {
      nxError(context, 'Tap the map to pick the Location.');
      return;
    }
    setState(() => _saving = true);
    try {
      final id = await RouteService().addPlace(name, _pin!.latitude, _pin!.longitude);
      if (!mounted) return;
      nxSuccess(context, 'Place Added. Everyone can see "$name" now.');
      Navigator.of(context).pop(id);
    } on PostgrestException catch (e) {
      debugPrint('add_place: ${e.message} | ${e.code}');
      if (mounted) {
        nxError(
          context,
          e.hint == 'nexride_user'
              ? e.message
              : 'Could not add the place. Please try again.',
        );
      }
    } catch (e) {
      debugPrint('add_place: $e');
      if (mounted) {
        nxError(context, 'Could not add the place. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      appBar: AppBar(
        title: const Text('Add New Place'),
        backgroundColor: Colors.white,
        foregroundColor: Nx.ink,
        elevation: 0,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: TextField(
              controller: _name,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Place Name',
                hintText: 'e.g. ZUS Coffee Tanjong Malim',
                filled: true,
                fillColor: Colors.white,
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Tap the map to drop the pin where Passengers get on or off.',
                style: TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: GoogleMap(
                  initialCameraPosition: CameraPosition(
                    target: _start,
                    zoom: 14.5,
                  ),
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: true,
                  onTap: (p) => setState(() => _pin = p),
                  polylines: {
                    if (widget.route.length > 1)
                      Polyline(
                        polylineId: const PolylineId('route'),
                        points: widget.route,
                        color: Nx.purple,
                        width: 4,
                      ),
                  },
                  markers: {
                    if (_pin != null)
                      Marker(markerId: const MarkerId('pin'), position: _pin!),
                  },
                ),
              ),
            ),
          ),
          // The pinned location, shown before Submit so the user can check it.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _pin == null ? Nx.redSoft : Nx.greenSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    _pin == null ? Icons.location_off_outlined : Icons.place_rounded,
                    size: 18,
                    color: _pin == null ? Nx.red : Nx.green,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _pin == null
                          ? 'No Location Pinned Yet'
                          : 'Pinned Location: ${_pin!.latitude.toStringAsFixed(5)}, ${_pin!.longitude.toStringAsFixed(5)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _pin == null ? Nx.red : Nx.green,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Nx.purple,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Submit',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
