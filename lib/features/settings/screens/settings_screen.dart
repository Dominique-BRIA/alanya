import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/alanya_id_formatter.dart';
import '../../../core/version_app.dart';
import '../../../core/biometric_service.dart';
import '../../../core/geo_service.dart';
import '../../../core/maintenance.dart';
import '../../geo/screens/geo_disclosure_screen.dart';
import '../../../core/pages_legales.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/alanya_wordmark.dart';
import '../../../widgets/avatar_circle.dart';
import '../../../widgets/back_app_bar.dart';
import '../../auth/auth_controller.dart';
import '../../account/screens/change_password_screen.dart';
import '../../account/screens/delete_account_screen.dart';
import '../../account/screens/profile_screen.dart';
import '../../account/screens/avatar_viewer_screen.dart';
import '../../parametres/screens/sauvegarde_chiffree_screen.dart';
import 'privacy_settings_screen.dart';
import 'empreinte_screen.dart';
import 'login_history_screen.dart';
import 'pays_mobile_screen.dart';
import 'recuperation_screen.dart';
import '../../blocked/screens/blocked_users_screen.dart';
import '../../chat/screens/starred_messages_screen.dart';
import '../deconnexion.dart';
import '../dissocier_telephone.dart';
import '../widgets/preferences_section.dart';
import 'stockage_screen.dart';
import '../../comptes/comptes_telephone_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _biometricEnabled = false;
  bool _biometricAvailable = false;
  String _biometricType = "Chargement...";
  bool _loadingBiometric = true;

  @override
  void initState() {
    super.initState();
    _loadBiometric();
    _chargerSuivi();
    unawaited(Maintenance.verifier());
  }

  /*
   * 🔴 L'INTERRUPTEUR DU SUIVI DE POSITION (18/11/2026, demande du user,
   * publication sur le Play Store).
   *
   * Un agent qui avait accepté le suivi ne pouvait l'arrêter qu'en retirant
   * l'autorisation de position dans les réglages d'Android. La règle de
   * Google sur la position en arrière-plan attend qu'on puisse le couper
   * depuis l'application, aussi simplement qu'on l'a accepté.
   *
   * ⚠️ RÉSERVÉ AUX COMPTES CONCERNÉS (`user.suiviPosition` : rattachés à une
   * entreprise). Un particulier ne voit rien.
   *
   * Couper : le consentement passe à « refusé » (sur l'appareil et au
   * serveur, qui en informe l'entreprise) et le suivi s'arrête aussitôt.
   * Rallumer : l'écran d'information s'ouvre de nouveau — jamais d'accord
   * sans lui —, puis le suivi redémarre.
   */
  ConsentementGeo? _suivi;
  bool _suiviEnCours = false;

  Future<void> _chargerSuivi() async {
    final user = context.read<AuthController>().user;
    if (user == null || !user.suiviPosition) return;
    final c = await GeoService.instance.consentement(user.id);
    if (mounted) setState(() => _suivi = c);
  }

  Future<void> _basculerSuivi(bool activer) async {
    final user = context.read<AuthController>().user;
    if (user == null || _suiviEnCours) return;
    setState(() => _suiviEnCours = true);
    try {
      if (activer) {
        final accepte = await Navigator.of(context).push<bool>(
          MaterialPageRoute(builder: (_) => GeoDisclosureScreen(userId: user.id)),
        );
        if (accepte == true) {
          await GeoService.instance.demarrer(
            userId: user.id,
            intervalleMin: user.suiviPositionIntervalleMin,
          );
        }
      } else {
        final confirme = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr(ctx, 'geo_couper_titre')),
            content: Text(tr(ctx, 'geo_couper_texte')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, 'cancel'))),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(ctx, 'geo_couper_action'))),
            ],
          ),
        );
        if (confirme == true) {
          await GeoService.instance.enregistreConsentement(user.id, false);
          await GeoService.instance.arreter();
        }
      }
    } finally {
      if (mounted) setState(() => _suiviEnCours = false);
      await _chargerSuivi();
    }
  }

  Future<void> _loadBiometric() async {
    try {
      final enabled = await BiometricService.isEnabled();
      final available = await BiometricService.isAvailable();
      final desc = await BiometricService.getBiometricDescription();
      if (mounted) {
        setState(() {
          _biometricEnabled = enabled;
          _biometricAvailable = available;
          _biometricType = desc;
          _loadingBiometric = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _biometricEnabled = false;
          _biometricAvailable = false;
          _biometricType = tr(context, 'error');
          _loadingBiometric = false;
        });
      }
    }
  }

  Future<void> _toggleBiometric(bool value) async {
    if (value) {
      if (!_biometricAvailable) {
        _snack(tr(context, 'set_biometric_unavailable'));
        return;
      }
      /*
       * 🐛 ON ACTIVAIT SANS RIEN VÉRIFIER : un verrou qui ne pouvait pas
       * s'ouvrir s'activait quand même, et l'on restait bloqué au lancement
       * suivant. Comme Talky : une empreinte (ou le code de l'appareil)
       * RÉUSSIE d'abord — elle prouve que le déverrouillage fonctionnera.
       */
      final ok = await BiometricService.authenticateWithFallback();
      if (!mounted) return;
      if (!ok) {
        _snack(tr(context, 'set_biometric_refused'));
        return;
      }
      await BiometricService.setEnabled(true);
      // ⚠️ `tr()` LIT LE CONTEXTE, ce qu'un libellé en dur ne faisait pas :
      // après un `await`, l'écran a pu être quitté, et lire le contexte d'un
      // widget démonté lève. La garde protège aussi le `setState` qui suit,
      // lequel n'en avait aucune.
      if (!mounted) return;
      setState(() => _biometricEnabled = true);
      _snack(tr(context, 'set_biometric_on'));
    } else {
      await BiometricService.setEnabled(false);
      if (!mounted) return;
      setState(() => _biometricEnabled = false);
      _snack(tr(context, 'set_biometric_off'));
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthController>().user;

    return Scaffold(
      appBar: backAppBar(context, tr(context, 'settings')),
      body: ListView(
        children: [
          // PROFIL
          _sectionHeader(tr(context, 'set_section_profile')),
          _card(
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              // Toucher la photo l'affiche ; le reste du cadre mène au profil
              // (01/11/2026, demande du user).
              leading: AvatarCircle(
                name: user?.pseudo ?? "?",
                avatarUrl: user?.avatarUrl,
                radius: 28,
                backgroundColor: AlanyaColors.terracotta,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => AvatarViewerScreen(
                    name: user?.nom ?? user?.pseudo ?? "?",
                    avatarUrl: user?.avatarUrl,
                  ),
                )),
              ),
              title: Text(user?.pseudo ?? tr(context, 'set_user_fallback'),
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16)),
              // Le repli « — » reste hors du formateur : celui-ci ne garde que
              // les chiffres et effacerait le tiret.
              subtitle: Text(
                  tr(context, 'home_alanya_id', {
                    'id': user == null
                        ? '—'
                        : formatAlanyaId(user.publicNumber)
                  }),
                  style: TextStyle(
                      fontSize: 13,
                      // Clair inchangé : `_muted` vaut grey500 en clair.
                      color: alanyaIdOf(context, AlanyaColors.grey500))),
              trailing: _chevron(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ProfileScreen()),
              ),
            ),
          ),

          // SECURITE
          _sectionHeader(tr(context, 'set_section_security')),
          _settingsTile(
            icon: Icons.shield_outlined,
            iconColor: _positive,
            title: tr(context, 'set_privacy'),
            subtitle: tr(context, 'set_privacy_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PrivacySettingsScreen()),
            ),
          ),
          /*
           * ⚠️ DANS « SÉCURITÉ », juste après la confidentialité. C'est là qu'on
           * va chercher ce qui touche à ses clés et à son compte — une section
           * à part se serait ajoutée à une liste déjà longue, pour un réglage
           * qu'on fait une fois.
           */
          _settingsTile(
            icon: Icons.backup_outlined,
            iconColor: _positive,
            title: 'Sauvegarde chiffrée',
            subtitle: 'Retrouver vos messages chiffrés sur un autre appareil',
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const SauvegardeChiffreeScreen()),
            ),
          ),
          _settingsTile(
            icon: Icons.history,
            iconColor: _positive,
            title: tr(context, 'set_login_history'),
            subtitle: tr(context, 'set_login_history_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LoginHistoryScreen()),
            ),
          ),
          // Retrouver qui a fait sortir une copie d'un document sensible, à
          // partir de l'empreinte écrite sur ses bords (24/10/2026).
          // Montré seulement si l'administration l'a rouvert (30/12/2026).
          ValueListenableBuilder<bool>(
            valueListenable: Maintenance.verificationEmpreinte,
            builder: (context, ouverte, _) => ouverte
                ? _settingsTile(
                    icon: Icons.fingerprint,
                    iconColor: _positive,
                    title: tr(context, 'emp_titre'),
                    subtitle: tr(context, 'emp_sous_titre'),
                    trailing: _chevron(),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const EmpreinteScreen()),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          _settingsTile(
            icon: Icons.lock_outline,
            iconColor: _accent,
            title: tr(context, 'set_change_password'),
            subtitle: tr(context, 'set_change_password_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ChangePasswordScreen()),
            ),
          ),
          // Pays et telephone. Place dans SECURITE : le numero se change sous
          // mot de passe, et le pays conditionne l indicatif applique au numero.
          _settingsTile(
            icon: Icons.public_outlined,
            iconColor: _accent,
            title: tr(context, 'settings_country_phone'),
            subtitle: tr(context, 'settings_country_phone_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PaysMobileScreen()),
            ),
          ),
          // Récupération du compte : revoir son code, ou ajouter une adresse.
          //
          // ⚠️ Montré à TOUS les comptes, y compris ceux qui ont une adresse et
          // donc pas de code : l'écran le dit lui-même. Le masquer aurait
          // demandé de connaître l'état du compte AVANT d'ouvrir les réglages,
          // et une entrée qui apparaît ou non selon le compte est plus
          // déroutante qu'un écran qui explique.
          _settingsTile(
            icon: Icons.key_outlined,
            iconColor: _accent,
            title: tr(context, 'security_recovery_id'),
            subtitle: tr(context, 'security_recovery_id_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RecuperationScreen()),
            ),
          ),
          _settingsTile(
            icon: _biometricEnabled
                ? Icons.fingerprint
                : Icons.fingerprint_outlined,
            iconColor: _biometricEnabled ? _positive : _mutedIcon,
            title: tr(context, 'set_biometric_lock'),
            subtitle: _loadingBiometric
                ? tr(context, 'loading')
                : (!_biometricAvailable
                    ? tr(context, 'set_unavailable_here')
                    : (_biometricEnabled
                        ? tr(context, 'set_enabled_tap_off', {'type': _biometricType})
                        : tr(context, 'set_disabled_tap_on'))),
            trailing: _loadingBiometric
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: _biometricEnabled
                          ? _positive.withValues(alpha: 0.1)
                          : _chipOffBg,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _biometricEnabled ? "ON" : "OFF",
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _biometricEnabled ? _positive : _muted,
                      ),
                    ),
                  ),
            onTap: _loadingBiometric
                ? null
                : () => _toggleBiometric(!_biometricEnabled),
          ),
          if (user?.suiviPosition == true && _suivi != null)
            _settingsTile(
              icon: _suivi == ConsentementGeo.accepte
                  ? Icons.my_location
                  : Icons.location_disabled_outlined,
              iconColor: _suivi == ConsentementGeo.accepte ? _positive : _mutedIcon,
              title: tr(context, 'geo_reglage_titre'),
              subtitle: tr(context,
                  _suivi == ConsentementGeo.accepte ? 'geo_reglage_actif' : 'geo_reglage_inactif'),
              trailing: _suiviEnCours
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Switch(
                      value: _suivi == ConsentementGeo.accepte,
                      onChanged: (v) => _basculerSuivi(v),
                    ),
              onTap: _suiviEnCours
                  ? null
                  : () => _basculerSuivi(_suivi != ConsentementGeo.accepte),
            ),
          _settingsTile(
            icon: Icons.star,
            iconColor: AlanyaColors.gold,
            title: tr(context, 'set_starred'),
            subtitle: tr(context, 'set_starred_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StarredMessagesScreen()),
            ),
          ),
          _settingsTile(
            icon: Icons.block,
            iconColor: themed(context,
                light: Colors.red.shade400, dark: AlanyaColors.erreurNuit),
            title: tr(context, 'set_blocked'),
            subtitle: tr(context, 'set_blocked_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const BlockedUsersScreen()),
            ),
          ),
          // La place prise sur le téléphone, et de quoi en libérer (11/11/2026).
          _settingsTile(
            icon: Icons.sd_storage_outlined,
            iconColor: _accent,
            title: tr(context, 'stock_titre'),
            subtitle: tr(context, 'stock_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StockageScreen()),
            ),
          ),

          // PREFERENCES — partagées avec l écran Profil (même bloc, une
          // seule définition). Voir `preferences_section.dart`.
          _sectionHeader(tr(context, 'set_section_preferences')),
          const PreferencesSection(),

          // COMPTE
          _sectionHeader(tr(context, 'set_section_account')),
          _settingsTile(
            icon: Icons.info_outline,
            iconColor: _muted,
            title: tr(context, 'set_about'),
            subtitle: tr(context, 'set_version', {'v': VersionApp.affichee}),
            trailing: _chevron(),
            onTap: () => _showAbout(),
          ),
          // Les comptes gardés sur ce téléphone : changer, ajouter, dissocier.
          _settingsTile(
            icon: Icons.switch_account_outlined,
            iconColor: _accent,
            title: tr(context, 'comptes_titre'),
            subtitle: tr(context, 'comptes_reglage_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const ComptesTelephoneScreen(connecte: true)),
            ),
          ),
          /*
           * Un compte, un téléphone : tant que celui-ci n'est pas dissocié, un
           * autre téléphone est refusé à la connexion. Une déconnexion
           * ordinaire ne dissocie rien — d'où un geste à part, bien visible.
           */
          _settingsTile(
            icon: Icons.phonelink_erase_outlined,
            iconColor: _danger,
            title: tr(context, 'dissoc_title'),
            subtitle: tr(context, 'dissoc_sub'),
            trailing: _chevron(),
            onTap: () => dissocierCeTelephone(context),
          ),
          _settingsTile(
            icon: Icons.delete_forever_outlined,
            iconColor: themed(context,
                light: AlanyaColors.error, dark: AlanyaColors.erreurNuit),
            title: tr(context, 'set_delete_account'),
            subtitle: tr(context, 'set_delete_account_sub'),
            trailing: _chevron(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DeleteAccountScreen()),
            ),
          ),
          // Les pages légales (18/11/2026, exigence du Play Store).
          _settingsTile(
            icon: Icons.description_outlined,
            iconColor: themed(context, light: AlanyaColors.grey600, dark: AlanyaColors.craie2),
            title: tr(context, 'legal_conditions'),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => PagesLegales.ouvrir(context, PagesLegales.conditions),
          ),
          _settingsTile(
            icon: Icons.privacy_tip_outlined,
            iconColor: themed(context, light: AlanyaColors.grey600, dark: AlanyaColors.craie2),
            title: tr(context, 'legal_confidentialite'),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => PagesLegales.ouvrir(context, PagesLegales.confidentialite),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              // Mêmes gardes que depuis le profil : voir `deconnexion.dart`.
              onPressed: () => confirmerDeconnexion(context),
              icon: Icon(Icons.logout, color: _danger),
              label: Text(tr(context, 'logout'), style: TextStyle(color: _danger)),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                side: BorderSide(
                    color: themed(context,
                        light: Colors.red.shade200,
                        dark: AlanyaColors.erreurNuit.withValues(alpha: 0.35))),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(title.toUpperCase(),
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _muted,
              letterSpacing: 1.2)),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: themed(context,
            light: Colors.white, dark: surfacesOf(context).surface),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: themed(context,
                light: AlanyaColors.grey200, dark: AlanyaColors.ligne),
            width: 0.5),
      ),
      child: child,
    );
  }

  // --- Couleurs theme-aware (le mode clair reste inchangé) ---
  Color get _muted =>
      themed(context, light: AlanyaColors.grey500, dark: AlanyaColors.craie2);
  Color get _mutedIcon =>
      themed(context, light: AlanyaColors.grey400, dark: AlanyaColors.craie2);
  Color get _accent => themed(context,
      light: AlanyaColors.terracotta, dark: AlanyaColors.terracottaNuit);
  Color get _positive => themed(context,
      light: AlanyaColors.forest, dark: AlanyaColors.indigoLight);
  Color get _danger =>
      themed(context, light: Colors.red, dark: AlanyaColors.erreurNuit);
  // Fond de la pastille ON/OFF à l'état éteint.
  Color get _chipOffBg => themed(context,
      light: AlanyaColors.grey200, dark: surfacesOf(context).surfaceHaute);

  Widget _chevron() => Icon(Icons.chevron_right,
      color: themed(context, light: Colors.grey, dark: AlanyaColors.craie2));

  Widget _settingsTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: iconColor, size: 22),
        ),
        title: Text(title,
            style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15)),
        subtitle: subtitle != null
            ? Text(subtitle, style: TextStyle(fontSize: 12, color: _muted))
            : null,
        trailing: trailing,
        onTap: onTap,
      ),
    );
  }

  void _showAbout() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              "assets/images/app_icon.png",
              width: 72,
              height: 72,
              errorBuilder: (_, __, ___) => Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [
                    AlanyaColors.terracotta,
                    AlanyaColors.terracottaDark
                  ]),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Center(
                    child:
                        Icon(Icons.chat_bubble, size: 36, color: Colors.white)),
              ),
            ),
            const SizedBox(height: 16),
            const AlanyaWordmark(fontSize: 22, letterSpacing: 2),
            const SizedBox(height: 4),
            Text(tr(context, 'set_version', {'v': VersionApp.affichee}), style: TextStyle(color: _muted)),
            const SizedBox(height: 8),
            Text(tr(context, 'set_app_description'),
                style: TextStyle(color: _muted, fontSize: 13)),
            const SizedBox(height: 16),
            Text(tr(context, 'set_copyright'),
                style: TextStyle(color: _mutedIcon, fontSize: 11)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr(context, 'close'))),
        ],
      ),
    );
  }
}
