import 'package:flutter/material.dart';

import '../../theme/admin_theme.dart';
import 'maps_loaded_stub.dart'
    if (dart.library.js_interop) 'maps_loaded_web.dart';

/// Frame for a Google map in the admin console.
///
/// Each new Maps JavaScript map counts as one map load (free up to
/// 10,000 / month), so the map is only created once the box is on screen.
/// After that the same map stays alive: rebuilds only update its markers,
/// they do not load a new map.
class AdminMapBox extends StatefulWidget {
  const AdminMapBox({
    super.key,
    required this.height,
    required this.map,
    this.overlay,
    this.error = false,
  });

  final double height;

  /// Builds the GoogleMap (only after the box is first visible).
  final WidgetBuilder map;

  /// Drawn on top of the map (e.g. a label in a corner).
  final Widget? overlay;

  /// Red border (e.g. "put the pin on the map").
  final bool error;

  @override
  State<AdminMapBox> createState() => _AdminMapBoxState();
}

class _AdminMapBoxState extends State<AdminMapBox> {
  bool _visible = false;
  final _mapKey = GlobalKey();
  ScrollPosition? _scroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_visible) return;
    _scroll?.removeListener(_check);
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _scroll?.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (_visible || !mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final screen = MediaQuery.sizeOf(context).height;
    if (top < screen && top + box.size.height > 0) {
      _scroll?.removeListener(_check);
      setState(() => _visible = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (!googleMapsLoaded()) {
      content = const _Unavailable();
    } else if (!_visible) {
      content = const ColoredBox(color: W.tableHead);
    } else {
      content = KeyedSubtree(key: _mapKey, child: widget.map(context));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(W.rControl),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          border: Border.all(color: widget.error ? W.dangerDot : W.border),
          borderRadius: BorderRadius.circular(W.rControl),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [content, ?widget.overlay],
        ),
      ),
    );
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: W.tableHead,
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.map_outlined, size: 22, color: W.subtle),
            SizedBox(height: 6),
            Text(
              'Map unavailable. Add WEB_MAPS_KEY in web/maps_key.js.',
              textAlign: TextAlign.center,
              style: W.small,
            ),
          ],
        ),
      ),
    ),
  );
}
