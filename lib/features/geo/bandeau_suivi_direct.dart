import 'package:flutter/material.dart';

import '../../core/geo_service.dart';
import '../../l10n/app_localizations.dart';
import '../settings/screens/settings_screen.dart';

/// « Votre position est suivie en direct », en haut de l'accueil (30/12/2026).
///
/// 🔴 IL NE SE FERME PAS : c'est la promesse faite à la personne quand elle a
/// accepté. Il disparaît quand plus personne ne regarde. Un appui mène aux
/// réglages, où le suivi se coupe.
class BandeauSuiviDirect extends StatelessWidget {
  const BandeauSuiviDirect({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: GeoService.instance.suiviEnDirect,
      builder: (context, suivi, _) {
        if (!suivi) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        return Material(
          color: cs.surfaceContainerHighest,
          child: InkWell(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.share_location, size: 20, color: cs.onSurface),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      tr(context, 'geo_direct_bandeau'),
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface),
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
