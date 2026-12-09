import 'package:flutter/material.dart';

import '../../../core/widgets/nx_snackbar.dart';
import '../vehicle_service.dart';
import 'add_edit_vehicle_screen.dart';

const Color _nexRidePurple = Color(0xFF6A2C91);

class VehicleManagementScreen extends StatefulWidget {
  const VehicleManagementScreen({super.key});

  @override
  State<VehicleManagementScreen> createState() =>
      _VehicleManagementScreenState();
}

class _VehicleManagementScreenState extends State<VehicleManagementScreen> {
  final VehicleService _vehicleService = VehicleService();

  List<Map<String, dynamic>> _vehicles = [];
  bool _isLoading = true;
  bool _hasError = false;
  bool _isOpeningForm = false;
  final Set<String> _deletingVehicleIds = {};

  @override
  void initState() {
    super.initState();
    _loadVehicles();
  }

  Future<void> _loadVehicles() async {
    if (!mounted) return;

    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final vehicles = await _vehicleService.getMyVehicles();

      if (!mounted) return;

      setState(() {
        _vehicles = vehicles;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _hasError = true;
        _isLoading = false;
      });
    }
  }

  Future<void> _openVehicleForm({Map<String, dynamic>? vehicle}) async {
    if (_isOpeningForm) return;

    setState(() => _isOpeningForm = true);

    try {
      final result = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => AddEditVehicleScreen(vehicle: vehicle),
        ),
      );

      if (!mounted) return;

      if (result == true) {
        await _loadVehicles();
      }
    } finally {
      if (mounted) {
        setState(() => _isOpeningForm = false);
      }
    }
  }

  Future<void> _confirmDelete(Map<String, dynamic> vehicle) async {
    final vehicleId = vehicle['id']?.toString();

    if (vehicleId == null || vehicleId.isEmpty) return;
    if (_deletingVehicleIds.contains(vehicleId)) return;

    final model = vehicle['vehicle_model']?.toString() ?? 'this vehicle';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Delete vehicle?'),
        content: Text(
          'Are you sure you want to delete $model? '
          'This action cannot be undone.',
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: _nexRidePurple),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _deletingVehicleIds.add(vehicleId));

    try {
      await _vehicleService.deleteVehicle(vehicleId);

      if (!mounted) return;

      setState(() {
        _vehicles.removeWhere((item) => item['id']?.toString() == vehicleId);
      });

      nxSuccess(context, 'Vehicle deleted.');
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to delete vehicle. Please try again.'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _deletingVehicleIds.remove(vehicleId));
      }
    }
  }

  Widget _buildVehicleCard(Map<String, dynamic> vehicle) {
    final vehicleId = vehicle['id']?.toString() ?? '';
    final model = vehicle['vehicle_model']?.toString() ?? 'Vehicle';
    final color = vehicle['color']?.toString() ?? 'Not specified';
    final capacity = vehicle['seat_capacity']?.toString() ?? '-';
    final isDeleting = _deletingVehicleIds.contains(vehicleId);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE7DFEC)),
        boxShadow: [
          BoxShadow(
            color: _nexRidePurple.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1EAF5),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.directions_car_rounded,
                  color: _nexRidePurple,
                  size: 30,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '$color • $capacity passenger(s)',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                enabled: !isDeleting,
                color: Colors.white,
                onSelected: (value) {
                  if (value == 'edit') {
                    _openVehicleForm(vehicle: vehicle);
                  } else if (value == 'delete') {
                    _confirmDelete(vehicle);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'edit',
                    child: Row(
                      children: [
                        Icon(
                          Icons.edit_outlined,
                          color: _nexRidePurple,
                          size: 20,
                        ),
                        SizedBox(width: 10),
                        Text('Edit vehicle'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(Icons.delete_outline, color: Colors.red, size: 20),
                        SizedBox(width: 10),
                        Text('Delete vehicle'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.shield_outlined, size: 18, color: _nexRidePurple),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Registration details are kept private here.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
              ],
            ),
          ),
          if (isDeleting) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(
              color: _nexRidePurple,
              backgroundColor: Color(0xFFF1EAF5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                color: const Color(0xFFF1EAF5),
                borderRadius: BorderRadius.circular(30),
              ),
              child: const Icon(
                Icons.directions_car_outlined,
                size: 52,
                color: _nexRidePurple,
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'No vehicles yet',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Add your vehicle information to get started '
              'with offering rides on NexRide.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, height: 1.5),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _isOpeningForm ? null : () => _openVehicleForm(),
              icon: const Icon(Icons.add),
              label: const Text('Add Your First Vehicle'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _nexRidePurple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                elevation: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFCFAFD),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: _nexRidePurple,
        elevation: 0,
        title: const Text(
          'My Vehicles',
          style: TextStyle(color: Colors.black87, fontWeight: FontWeight.w600),
        ),
      ),
      floatingActionButton: _vehicles.isEmpty || _isLoading || _hasError
          ? null
          : FloatingActionButton.extended(
              onPressed: _isOpeningForm ? null : () => _openVehicleForm(),
              backgroundColor: _nexRidePurple,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Add Vehicle'),
            ),
      body: SafeArea(
        child: RefreshIndicator(
          color: _nexRidePurple,
          onRefresh: _loadVehicles,
          child: _isLoading
              ? ListView(
                  physics: AlwaysScrollableScrollPhysics(),
                  children: [
                    SizedBox(height: 220),
                    Center(
                      child: CircularProgressIndicator(color: _nexRidePurple),
                    ),
                  ],
                )
              : _hasError
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(24),
                  children: [
                    const SizedBox(height: 140),
                    const Icon(
                      Icons.cloud_off_outlined,
                      color: _nexRidePurple,
                      size: 54,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Unable to load vehicles',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Please check your connection and try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black54),
                    ),
                    const SizedBox(height: 18),
                    Center(
                      child: ElevatedButton(
                        onPressed: _loadVehicles,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _nexRidePurple,
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Retry'),
                      ),
                    ),
                  ],
                )
              : _vehicles.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    SizedBox(
                      height: MediaQuery.sizeOf(context).height * 0.55,
                      child: _buildEmptyState(),
                    ),
                  ],
                )
              : ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
                  children: [
                    const Text(
                      'Manage your vehicle information',
                      style: TextStyle(fontSize: 14, color: Colors.black54),
                    ),
                    const SizedBox(height: 20),
                    ..._vehicles.map(_buildVehicleCard),
                  ],
                ),
        ),
      ),
    );
  }
}
