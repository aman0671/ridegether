import 'package:flutter/material.dart';

import '../theme/ride_gether_spacing.dart';

/// Caps dialog/sheet content at the spec 6 tablet width (440dp), centered;
/// effectively a no-op on phone widths where content is already narrower.
class ResponsiveDialogWidth extends StatelessWidget {
  const ResponsiveDialogWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: RideGetherSpacing.dialogMaxWidthTablet,
        ),
        child: child,
      ),
    );
  }
}
