import 'package:flutter/material.dart';

import '../../../core/utils/text_format.dart';
import '../vehicle_service.dart';
import '../../../core/widgets/nx_snackbar.dart';

const Color _nexRidePurple = Color(0xFF6A2C91);

class AddEditVehicleScreen extends StatefulWidget {
  const AddEditVehicleScreen({super.key, this.vehicle});

  /// When null, the screen creates a new vehicle.
  /// When provided, the screen edits the selected vehicle.
  final Map<String, dynamic>? vehicle;

  @override
  State<AddEditVehicleScreen> createState() => _AddEditVehicleScreenState();
}

class _AddEditVehicleScreenState extends State<AddEditVehicleScreen> {
  final _formKey = GlobalKey<FormState>();
  final _vehicleModelController = TextEditingController();
  final _registrationController = TextEditingController();
  final _colorController = TextEditingController();

  final VehicleService _vehicleService = VehicleService();

  int _seatCapacity = 4;
  bool _isSaving = false;

  bool get _isEditing => widget.vehicle != null;

  @override
  void initState() {
    super.initState();

    final vehicle = widget.vehicle;

    if (vehicle != null) {
      _vehicleModelController.text = vehicle['vehicle_model']?.toString() ?? '';

      _registrationController.text =
          vehicle['registration_number']?.toString() ?? '';

      _colorController.text = vehicle['color']?.toString() ?? '';

      final capacity = vehicle['seat_capacity'];

      if (capacity is int && capacity >= 1 && capacity <= 8) {
        _seatCapacity = capacity;
      }
    }
  }

  @override
  void dispose() {
    _vehicleModelController.dispose();
    _registrationController.dispose();
    _colorController.dispose();
    super.dispose();
  }

  Future<void> _saveVehicle() async {
    if (_isSaving) return;

    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    // Tidy what was typed: "myvi" → "Myvi", "wxy  2048" → "WXY 2048".
    final model = nxTitleCase(_vehicleModelController.text);
    final plate = nxPlate(_registrationController.text);
    final colour = nxTitleCase(_colorController.text);

    try {
      if (_isEditing) {
        await _vehicleService.updateVehicle(
          vehicleId: widget.vehicle!['id'].toString(),
          vehicleModel: model,
          registrationNumber: plate,
          color: colour,
          seatCapacity: _seatCapacity,
        );
      } else {
        await _vehicleService.addVehicle(
          vehicleModel: model,
          registrationNumber: plate,
          color: colour,
          seatCapacity: _seatCapacity,
        );
      }

      if (!mounted) return;

      showAppSnack(context, 'Vehicle saved successfully.');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;

      debugPrint('Save vehicle failed: $error');
      showAppSnack(
        context,
        'Unable to save vehicle. ${_friendlyError(error)}',
        success: false,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  String _friendlyError(Object error) {
    final message = error.toString();

    if (message.contains('vehicles_registration_unique') ||
        message.contains('duplicate key')) {
      return 'This registration number is already registered.';
    }

    if (message.contains('AuthException')) {
      return 'Please sign in again before saving.';
    }

    return 'Please check your information and try again.';
  }

  String? _requiredText(
    String? value, {
    required String fieldName,
    required int maxLength,
  }) {
    final text = value?.trim() ?? '';

    if (text.isEmpty) {
      return '$fieldName is required.';
    }

    if (text.length > maxLength) {
      return '$fieldName must not exceed $maxLength characters.';
    }

    return null;
  }

  InputDecoration _inputDecoration({
    required String label,
    required IconData icon,
    String? hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, color: _nexRidePurple),
      filled: true,
      fillColor: const Color(0xFFF7F5F9),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE3D8E8)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE3D8E8)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _nexRidePurple, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(
          _isEditing ? 'Edit Vehicle' : 'Add Vehicle',
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: Colors.black87,
          ),
        ),
        backgroundColor: Colors.white,
        foregroundColor: _nexRidePurple,
        elevation: 0,
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1EAF5),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.directions_car_rounded,
                      size: 42,
                      color: _nexRidePurple,
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your Vehicle Details',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _nexRidePurple,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            'Enter accurate information for your rides.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 26),

              const Text(
                'Vehicle Information',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),

              TextFormField(
                controller: _vehicleModelController,
                textCapitalization: TextCapitalization.words,
                maxLength: 100,
                decoration: _inputDecoration(
                  label: 'Vehicle model',
                  hint: 'e.g. Perodua Myvi',
                  icon: Icons.directions_car_outlined,
                ),
                validator: (value) => _requiredText(
                  value,
                  fieldName: 'Vehicle model',
                  maxLength: 100,
                ),
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _registrationController,
                textCapitalization: TextCapitalization.characters,
                maxLength: 20,
                decoration: _inputDecoration(
                  label: 'Registration number',
                  hint: 'e.g. ABC 1234',
                  icon: Icons.confirmation_number_outlined,
                ),
                validator: (value) => _requiredText(
                  value,
                  fieldName: 'Registration number',
                  maxLength: 20,
                ),
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _colorController,
                textCapitalization: TextCapitalization.words,
                maxLength: 50,
                decoration: _inputDecoration(
                  label: 'Vehicle colour',
                  hint: 'e.g. White',
                  icon: Icons.palette_outlined,
                ),
                validator: (value) => _requiredText(
                  value,
                  fieldName: 'Vehicle colour',
                  maxLength: 50,
                ),
              ),
              const SizedBox(height: 12),

              DropdownButtonFormField<int>(
                initialValue: _seatCapacity,
                decoration: _inputDecoration(
                  label: 'Passenger capacity',
                  icon: Icons.event_seat_outlined,
                ),
                items: List.generate(
                  8,
                  (index) => DropdownMenuItem<int>(
                    value: index + 1,
                    child: Text('${index + 1} passenger(s)'),
                  ),
                ),
                onChanged: _isSaving
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _seatCapacity = value);
                        }
                      },
              ),
              const SizedBox(height: 18),

              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F5F9),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE3D8E8)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.shield_outlined, color: _nexRidePurple),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Your vehicle information is associated with '
                        'your account. Registration numbers should only '
                        'be shared with authorized users when needed.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.black87,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),

              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveVehicle,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _nexRidePurple,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: _nexRidePurple.withValues(
                      alpha: 0.5,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          _isEditing ? 'Save Changes' : 'Save Vehicle',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
