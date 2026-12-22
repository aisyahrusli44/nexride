import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/place_search.dart';
import '../../../core/utils/text_format.dart';
import '../services/campus_location_service.dart';

/// Areas used for places. 'OTHER' = around Tanjong Malim (KTM, Proton City…).
const Map<String, String> kAreaNames = {
  'KSAS': 'Kampus Sultan Azlan Shah',
  'KSAJS': 'Kampus Sultan Abdul Jalil Shah',
  'OTHER': 'Around Tanjong Malim',
};

const Map<String, String> kAreaShort = {
  'KSAS': 'KSAS',
  'KSAJS': 'KSAJS',
  'OTHER': 'Tanjong Malim',
};

/// Kept so older code still compiles.
const Map<String, String> kCampusNames = kAreaNames;

/// "Blok 1 · KSAS", "KTM Tanjong Malim · Tanjong Malim"
String locationLabel(Map<String, dynamic> l) {
  final code = l['location_code']?.toString().trim() ?? '';
  final name = l['location_name']?.toString() ?? '';
  final area =
      kAreaShort[l['campus']?.toString()] ?? l['campus']?.toString() ?? '';
  final title = code.isNotEmpty && code.toLowerCase() != name.toLowerCase()
      ? '$code - $name'
      : name;
  return '$title · $area';
}

/// Trips inside the same campus are allowed, so no campus is hidden.
/// Kept so older code still compiles.
String? blockedCampusFor(Map<String, dynamic>? other) => null;

/// Trips inside the same campus are allowed (fare is still km × RM 1).
/// Kept so older code still compiles; always false.
bool isSameCampusTrip(Map<String, dynamic> a, Map<String, dynamic> b) => false;

/// Old name, kept so older code still compiles.
String? otherCampusOf(Map<String, dynamic>? location) =>
    blockedCampusFor(location);

/// Searchable place list: filter by area, search, and add a new place.
Future<Map<String, dynamic>?> pickCampusLocation(
  BuildContext context, {
  required String title,
  String? blockCampus,
}) async {
  final service = CampusLocationService();
  var all = await service.getAllCampusLocations();
  if (!context.mounted) return null;

  final controller = TextEditingController();
  String area = 'ALL';

  final result = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheet) {
        final q = controller.text.trim();

        bool matches(Map<String, dynamic> l) {
          final campus = l['campus'].toString();
          if (area != 'ALL' && campus != area) return false;
          return placeMatches(l, q);
        }

        final list = all.where(matches).toList();
        final groups = <String, List<Map<String, dynamic>>>{};
        for (final key in ['KSAS', 'KSAJS', 'OTHER']) {
          final items = list.where((l) => l['campus'] == key).toList();
          if (items.isNotEmpty) groups[key] = items;
        }

        Future<void> addNew() async {
          final created = await _showAddPlaceDialog(
            context,
            service: service,
            initialName: controller.text.trim(),
            initialArea: area == 'ALL'
                ? (blockCampus == 'KSAS' ? 'KSAJS' : 'KSAS')
                : area,
          );
          if (created != null && sheetContext.mounted) {
            // Let the "Add place" dialog finish closing before closing this list.
            await Future<void>.delayed(const Duration(milliseconds: 350));
            if (sheetContext.mounted) Navigator.pop(sheetContext, created);
          }
        }

        Widget chip(String key, String label) {
          final on = area == key;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              selected: on,
              onSelected: (_) => setSheet(() => area = key),
              label: Text(label),
              showCheckmark: false,
              labelStyle: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : Nx.subtle,
              ),
              selectedColor: Nx.purple,
              backgroundColor: Colors.white,
              side: BorderSide(color: on ? Nx.purple : Nx.border),
              shape: const StadiumBorder(),
            ),
          );
        }

        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.of(context).viewInsets.bottom + 8,
            ),
            child: SizedBox(
              height: MediaQuery.of(context).size.height * 0.75,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Nx.ink,
                    ),
                  ),
                  if (blockCampus != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Places in $blockCampus are hidden — your other point is already there.',
                      style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    onChanged: (_) => setSheet(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search e.g. Blok 1, PTB, KTM, kolej',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: controller.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => setSheet(controller.clear),
                            ),
                      filled: true,
                      fillColor: Nx.page,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        chip('ALL', 'All'),
                        if (blockCampus != 'KSAS') chip('KSAS', 'KSAS'),
                        if (blockCampus != 'KSAJS') chip('KSAJS', 'KSAJS'),
                        chip('OTHER', 'Around Tanjong Malim'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final entry in groups.entries)
                          if (entry.key != blockCampus) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                              child: Text(
                                kAreaNames[entry.key]!.toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.muted,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                            ...entry.value.map((l) {
                              final code =
                                  l['location_code']?.toString().trim() ?? '';
                              final name = l['location_name'].toString();
                              final icon = entry.key == 'OTHER'
                                  ? Icons.storefront_outlined
                                  : Icons.location_on_outlined;
                              // Each place in its own box so the list is easy to read.
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Material(
                                  color: Colors.white,
                                  clipBehavior: Clip.antiAlias,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: const BorderSide(
                                      color: Color(0xFFC4C4CC),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    leading: NxTint(
                                      icon: icon,
                                      color: entry.key == 'OTHER'
                                          ? Nx.orange
                                          : Nx.purple,
                                      background: entry.key == 'OTHER'
                                          ? Nx.orangeSoft
                                          : Nx.purpleSoft,
                                      size: 36,
                                      iconSize: 18,
                                      radius: 10,
                                    ),
                                    title: Text(
                                      name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: Nx.ink,
                                      ),
                                    ),
                                    subtitle:
                                        code.isNotEmpty &&
                                            code.toLowerCase() !=
                                                name.toLowerCase()
                                        ? Text(
                                            code,
                                            style: const TextStyle(
                                              color: Nx.muted,
                                            ),
                                          )
                                        : null,
                                    onTap: () => Navigator.pop(
                                      sheetContext,
                                      Map<String, dynamic>.from(l),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        if (groups.keys.where((k) => k != blockCampus).isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              q.isEmpty
                                  ? 'No places yet.'
                                  : 'No place called "${controller.text.trim()}".',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Nx.muted),
                            ),
                          ),
                        const SizedBox(height: 4),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          leading: const NxTint(
                            icon: Icons.add_location_alt_outlined,
                            color: Nx.teal,
                            background: Nx.tealSoft,
                            size: 36,
                            iconSize: 18,
                            radius: 10,
                          ),
                          title: Text(
                            q.isEmpty
                                ? 'Add a new place'
                                : 'Add "${controller.text.trim()}" as a new place',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Nx.teal,
                            ),
                          ),
                          subtitle: const Text(
                            "Can't find it? Add it for everyone",
                          ),
                          onTap: addNew,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  // Wait for the sheet's close animation before disposing.
  Future.delayed(const Duration(milliseconds: 400), controller.dispose);
  return result;
}

Future<Map<String, dynamic>?> _showAddPlaceDialog(
  BuildContext context, {
  required CampusLocationService service,
  required String initialName,
  required String initialArea,
}) {
  final nameController = TextEditingController(text: initialName);
  final codeController = TextEditingController();
  var area = initialArea;
  var saving = false;
  String? error;

  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialog) => AlertDialog(
        title: const Text('Add a new place'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: area,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Area'),
              items: kAreaNames.entries
                  .map(
                    (e) => DropdownMenuItem(
                      value: e.key,
                      child: Text(
                        e.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setDialog(() => area = v ?? area),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameController,
              autofocus: initialName.isEmpty,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Place name',
                hintText: 'e.g. Kedai Mamak Proton City',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: codeController,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Short code (optional)',
                hintText: 'e.g. KMP',
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(
                error!,
                style: const TextStyle(color: Nx.red, fontSize: 12.5),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: saving
                ? null
                : () async {
                    final name = nxTitleCase(nameController.text);
                    if (name.length < 3) {
                      setDialog(
                        () => error = 'Please enter at least 3 letters.',
                      );
                      return;
                    }
                    setDialog(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      final created = await service.addLocation(
                        campus: area,
                        locationName: name,
                        locationCode: nxPlate(codeController.text),
                      );
                      if (dialogContext.mounted) {
                        Navigator.pop(dialogContext, created);
                      }
                    } catch (e) {
                      setDialog(() {
                        saving = false;
                        error = 'Could not add place. Please try again.';
                      });
                    }
                  },
            child: Text(saving ? 'Adding…' : 'Add place'),
          ),
        ],
      ),
    ),
  ).whenComplete(() {
    Future.delayed(const Duration(milliseconds: 400), () {
      nameController.dispose();
      codeController.dispose();
    });
  });
}

/// Tappable white field with a small label, used on forms.
class NxFieldButton extends StatelessWidget {
  const NxFieldButton({
    super.key,
    required this.label,
    required this.value,
    required this.leading,
    required this.onTap,
    this.empty = false,
  });

  final String label;
  final String value;
  final Widget leading;
  final VoidCallback onTap;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Nx.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              SizedBox(width: 18, child: Center(child: leading)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Nx.muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: empty ? Nx.faint : Nx.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Purple header used by form screens (back arrow, title, subtitle).
class NxFormHeader extends StatelessWidget {
  const NxFormHeader({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      color: Nx.purple,
      padding: EdgeInsets.fromLTRB(12, top + 8, 20, 44),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              ),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                subtitle!,
                style: const TextStyle(fontSize: 13, color: Nx.onPurpleMuted),
              ),
            ),
        ],
      ),
    );
  }
}

/// − value + stepper.
class NxStepper extends StatelessWidget {
  const NxStepper({
    super.key,
    required this.value,
    required this.onMinus,
    required this.onPlus,
    this.minusLabel,
    this.plusLabel,
  });

  final String value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  final String? minusLabel;
  final String? plusLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 44,
          height: 44,
          child: OutlinedButton(
            onPressed: onMinus,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              side: const BorderSide(color: Nx.border, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              foregroundColor: Nx.ink,
            ),
            child: Icon(Icons.remove_rounded, semanticLabel: minusLabel),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: Nx.ink,
            ),
          ),
        ),
        SizedBox(
          width: 44,
          height: 44,
          child: ElevatedButton(
            onPressed: onPlus,
            style: ElevatedButton.styleFrom(
              padding: EdgeInsets.zero,
              elevation: 0,
              backgroundColor: Nx.purple,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Icon(Icons.add_rounded, semanticLabel: plusLabel),
          ),
        ),
      ],
    );
  }
}

String nxDateLabel(DateTime d) {
  final now = DateTime.now();
  final diff = DateTime(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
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
  final s = '${d.day} ${m[d.month - 1]}';
  if (diff == 0) return 'Today, $s';
  if (diff == 1) return 'Tomorrow, $s';
  return s;
}

String nxTimeLabel(TimeOfDay t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}
