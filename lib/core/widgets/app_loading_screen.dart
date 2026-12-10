import 'package:flutter/material.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/app/spacing.dart';
import 'package:menwaal/app/surfaces.dart';

/// Matches the web splash so the first Flutter frame keeps the startup look.
class AppLoadingScreen extends StatelessWidget {
  const AppLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Soft.ground(context),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MenvalMark(size: 64),
            const SizedBox(height: Space.lg + Space.xs),
            SizedBox.square(
              dimension: 32,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: scheme.primary,
                backgroundColor: scheme.outlineVariant,
                value: MediaQuery.disableAnimationsOf(context) ? .25 : null,
                semanticsLabel: 'در حال بارگذاری منوال',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
