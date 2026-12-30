import 'package:flutter/material.dart';
import 'package:pin_code_fields/pin_code_fields.dart';
import 'package:provider/provider.dart';
import '../../../l10n/app_localizations.dart';

import '../../../core/api_client.dart';
import '../../../core/app_snackbar.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/back_app_bar.dart';
import '../auth_repository.dart';
import 'setup_screen.dart';
import '../../../core/erreur_lisible.dart';

/// Étape 2 : saisie du code OTP à 6 chiffres reçu par email.
class OtpScreen extends StatefulWidget {
  const OtpScreen({super.key, required this.email});
  final String email;

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  String _code = "";
  bool _loading = false;

  Future<void> _verify() async {
    if (_code.length != 6) {
      showAppSnackBar(tr(context, 'enter_6_digits'));
      return;
    }
    setState(() => _loading = true);
    try {
      final result = await context.read<AuthRepository>().verify(widget.email, _code);
      if (!context.mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => SetupScreen(
            setupToken: result.setupToken,
            publicNumber: result.publicNumber,
            // L'écran de fin le montre, comme pour une inscription sans
            // adresse (27/11/2026).
            idRecuperation: result.idRecuperation,
            avecAdresse: true,
          ),
        ),
      );
    } catch (e) {
      // `messageDErreur` traite déjà `ApiException` — et traduit ses refus à
      // code connu (30/12/2026) au lieu de montrer le message français du
      // serveur. Deux branches identiques n'avaient plus de raison d'être.
      if (!mounted) return;
      showAppSnackBar(messageDErreur(context, e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resend() async {
    try {
      await context.read<AuthRepository>().register(widget.email);
      showAppSnackBar(tr(context, 'new_code_sent'));
    } on ApiException catch (e) {
      if (!mounted) return;
      showAppSnackBar(messageDErreur(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: backAppBar(context, tr(context, 'confirmation')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text(
                tr(context, 'enter_code'),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                tr(context, 'code_sent_to', {'email': widget.email}),
                style: TextStyle(color: mutedOf(context, Colors.black54)),
              ),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.center,
                child: PinCodeTextField(
                  appContext: context,
                  length: 6,
                  keyboardType: TextInputType.number,
                  animationType: AnimationType.fade,
                  onChanged: (v) => _code = v,
                  onCompleted: (v) {
                    _code = v;
                    _verify();
                  },
                  pinTheme: PinTheme(
                    shape: PinCodeFieldShape.box,
                    borderRadius: BorderRadius.circular(10),
                    fieldHeight: 52,
                    fieldWidth: 44,
                    activeColor: accentOf(context),
                    selectedColor: accentOf(context),
                    inactiveColor: themed(context, light: AlanyaColors.sand, dark: AlanyaColors.ligne),
                    activeFillColor: themed(context, light: Colors.white, dark: surfacesOf(context).surface),
                    selectedFillColor: themed(context, light: Colors.white, dark: surfacesOf(context).surface),
                    inactiveFillColor: themed(context, light: Colors.white, dark: surfacesOf(context).surface),
                  ),
                  enableActiveFill: true,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _loading ? null : _verify,
                child: _loading
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(tr(context, 'verify')),
              ),
              TextButton(
                onPressed: _loading ? null : _resend,
                child: Text(tr(context, 'resend_code')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
