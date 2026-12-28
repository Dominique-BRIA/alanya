package com.alanya237.work

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.util.Log
import android.view.WindowManager
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Affichage de l'écran d'appel PAR-DESSUS L'ÉCRAN VERROUILLÉ.
 *
 * C'est ce qui manquait pour reproduire le comportement de WhatsApp : la
 * notification plein écran lance bien l'application, mais sans ces réglages
 * Android la place derrière le verrouillage. L'utilisateur doit alors
 * déverrouiller pour découvrir l'appel, souvent trop tard.
 *
 * ⚠️ ACTIVÉ À LA DEMANDE, JAMAIS EN PERMANENCE. Poser `showWhenLocked` dans le
 * manifeste rendrait TOUTE l'application accessible sans déverrouiller — donc
 * les conversations, les médias et les réglages. Ici Flutter n'allume le
 * comportement que le temps d'un appel entrant et l'éteint juste après, si bien
 * que le verrouillage protège l'application le reste du temps.
 *
 * 🔴 `FlutterFragmentActivity`, ET NON `FlutterActivity` : le verrou par
 * empreinte (`local_auth`) passe par `BiometricPrompt`, qui exige une
 * `FragmentActivity`. Avec `FlutterActivity`, chaque demande échouait aussitôt
 * (`no_fragment_activity`), lue comme un refus : la fenêtre d'empreinte ne
 * s'ouvrait JAMAIS (« le verrouillage biométrique ne marche pas du tout »,
 * user, 18/10/2026). La bonne classe avait été posée le 18/07 dans un
 * `MainActivity` voisin, supprimé le 29/07 comme orphelin — c'est celui-ci
 * qui servait. Même choix que l'application Talky de l'équipe.
 */
class MainActivity : FlutterFragmentActivity() {

    private companion object {
        const val CANAL = "alanya/ecran_verrouille"
        const val CANAL_ENREGISTREMENT = "alanya/enregistrement"
        const val CANAL_ECRAN_PROTEGE = "alanya/ecran_protege"
        const val CANAL_APPAREIL = "alanya/appareil"
        const val CANAL_CHIFFREMENT = "alanya/chiffrement"
        const val CANAL_COMPRESSION_VIDEO = "alanya/compression_video"
        const val CANAL_SIGNATURE = "alanya/signature"
        const val TAG_PROX = "AlanyaProximite"
    }

    /*
     * L'APPEL ENTRANT, COMME L'APPLICATION DE RÉFÉRENCE (06/11/2026).
     *
     * La sonnerie n'a plus besoin de cette activité : application fermée ou en
     * arrière-plan, c'est l'écran plein de CallKit (activité de
     * flutter_callkit_incoming, maquette `callkit_incoming_content.xml`) qui
     * passe par-dessus le verrouillage. Il ne reste que l'appel DÉCROCHÉ : le
     * bouton « Accepter » nous lance avec le décrochage dans l'intent, lu par
     * [CallAcceptFromIntent] — le seul canal sans course.
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Pas d'affichage par-dessus l'écran de verrouillage par défaut : il
        // n'est accordé que pendant un appel.
        handleCallAcceptIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleCallAcceptIntent(intent)
    }

    /**
     * Le décrochage voyage dans l'intent qui nous lance — voir
     * [CallAcceptFromIntent], qui explique pourquoi c'est le seul canal sans
     * course.
     */
    private fun handleCallAcceptIntent(intent: Intent?) {
        val callId = CallAcceptFromIntent.consommer(this, intent) ?: return
        Log.i("MainActivity", "décrochage lu dans l'intent callId=$callId")
        // Décroché depuis l'écran verrouillé : l'appel doit s'afficher tout de
        // suite, avant que Flutter ne soit prêt à le demander lui-même.
        runCatching { afficherParDessusVerrouillage(true) }
    }

    override fun onResume() {
        super.onResume()
        // L'app passe au premier plan : Flutter (RingtoneService) reprend la
        // sonnerie entrante. On coupe la sonnerie de liste jouée nativement
        // pour éviter le doublon (voir CustomRingtonePlayer).
        CustomRingtonePlayer.stop()
    }

    /**
     * Le moteur Flutter de CETTE activité — celui qui exécute l'appel. Retenu
     * pour aller y chercher le plugin WebRTC qui possède les pistes de l'appel,
     * et NON le `sharedSingleton` statique qui peut désigner un moteur
     * secondaire (voir `AppelEnregistreur.plugin`).
     */
    private var moteurFlutter: FlutterEngine? = null

    private var partageEcran: PartageEcranBridge? = null

    /** « X a fait une capture d'écran » (29/10/2026) : voir DetecteurCapture. */
    private var detecteurCapture: DetecteurCapture? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        moteurFlutter = flutterEngine
        // Fenetre flottante du systeme pendant un appel video (06/11/2026).
        PipBridge.attach(flutterEngine.dartExecutor.binaryMessenger, this)
        // Partage d'ecran en reunion (28/12/2026).
        partageEcran = PartageEcranBridge(flutterEngine, this)
        // Actions CallKit natives ↔ Flutter (refus, fin, retrait silencieux).
        CallNativeBridge.attach(flutterEngine.dartExecutor.binaryMessenger, this) { actif ->
            afficherParDessusVerrouillage(actif)
        }

        detecteurCapture = DetecteurCapture(
            this,
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "alanya/capture"),
        ).also { it.demarrer() }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
            .setMethodCallHandler { appel, resultat ->
                when (appel.method) {
                    "afficherParDessusVerrouillage" -> {
                        val actif = appel.argument<Boolean>("actif") ?: false
                        afficherParDessusVerrouillage(actif)
                        resultat.success(true)
                    }
                    // Service de premier plan qui maintient l'appel vivant
                    // quand l'application quitte l'écran. Voir
                    // CallForegroundService pour le détail des verrous.
                    "demarrerServiceAppel" -> {
                        val titre = appel.argument<String>("titre") ?: "Appel en cours"
                        val video = appel.argument<Boolean>("video") ?: false
                        val i = Intent(this, CallForegroundService::class.java).apply {
                            action = CallForegroundService.ACTION_DEMARRER
                            putExtra(CallForegroundService.EXTRA_TITRE, titre)
                            putExtra(CallForegroundService.EXTRA_VIDEO, video)
                        }
                        // 🐛 CRASH POSSIBLE (21/11/2026) : la communication
                        // s'établit parfois application en arrière-plan (on
                        // appelle puis on quitte l'écran). Android 14+ refuse
                        // alors un service micro/caméra, et l'exception levée
                        // DANS le service ferme l'application. Hors de l'écran,
                        // le démarrage attend donc le retour au premier plan
                        // (onStart) ; et tout refus est rattrapé ici.
                        if (lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) {
                            serviceAppelEnAttente = null
                            demarrerServiceAppel(i)
                        } else {
                            serviceAppelEnAttente = i
                        }
                        resultat.success(true)
                    }
                    // Écran éteint quand le téléphone est porté à l'oreille.
                    "capteurProximite" -> {
                        val actif = appel.argument<Boolean>("actif") ?: false
                        runCatching { reglerCapteurProximite(actif) }
                        resultat.success(true)
                    }
                    // 🐛 EN APPEL VIDÉO, L'ÉCRAN SE METTAIT EN VEILLE (user,
                    // 30/10/2026) : Android coupait alors la caméra, et le
                    // correspondant voyait une image figée jusqu'au prochain
                    // toucher. Tenu pendant tout l'appel vidéo, relâché à la fin.
                    "ecranAllume" -> {
                        val actif = appel.argument<Boolean>("actif") ?: false
                        runOnUiThread {
                            if (actif) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        resultat.success(true)
                    }
                    // Service de premier plan qui maintient les envois et
                    // téléchargements vivants application fermée. Voir
                    // TransferForegroundService pour les limites du type
                    // `dataSync`.
                    "demarrerServiceTransferts" -> {
                        val texte = appel.argument<String>("texte") ?: "Transfert en cours"
                        val i = Intent(this, TransferForegroundService::class.java).apply {
                            action = TransferForegroundService.ACTION_DEMARRER
                            putExtra(TransferForegroundService.EXTRA_TEXTE, texte)
                        }
                        // ⚠️ Peut ÉCHOUER : un service `dataSync` ne se démarre
                        // pas depuis l'arrière-plan (Android 12+). On ne laisse
                        // pas l'exception remonter — le transfert doit continuer
                        // même si le système refuse de le protéger.
                        runCatching {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(i)
                            } else {
                                startService(i)
                            }
                        }
                        resultat.success(true)
                    }
                    "arreterServiceTransferts" -> {
                        runCatching {
                            startService(
                                Intent(this, TransferForegroundService::class.java).apply {
                                    action = TransferForegroundService.ACTION_ARRETER
                                },
                            )
                        }
                        resultat.success(true)
                    }
                    "arreterServiceAppel" -> {
                        serviceAppelEnAttente = null
                        runCatching {
                            startService(
                                Intent(this, CallForegroundService::class.java).apply {
                                    action = CallForegroundService.ACTION_ARRETER
                                },
                            )
                        }
                        resultat.success(true)
                    }
                    else -> resultat.notImplemented()
                }
            }

        // ÉCRAN PROTÉGÉ — vue unique (02/10/2026). FLAG_SECURE interdit la
        // capture et l'enregistrement d'écran, et masque la fenêtre dans
        // l'aperçu des applications récentes. Posé à l'ouverture du
        // visionneur, retiré à sa fermeture : sur toute l'application, il
        // empêcherait aussi de capturer une conversation ordinaire.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL_ECRAN_PROTEGE)
            .setMethodCallHandler { appel, resultat ->
                when (appel.method) {
                    "activer" -> {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        resultat.success(true)
                    }
                    "desactiver" -> {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        resultat.success(true)
                    }
                    else -> resultat.notImplemented()
                }
            }

        // Le chiffrement des médias (format AGB1) par le processeur : voir
        // ChiffrementAgb1 — même sortie, beaucoup plus vite (18/10/2026).
        val canalChiffrement =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL_CHIFFREMENT)
        val chiffrement = ChiffrementAgb1(canalChiffrement)
        canalChiffrement.setMethodCallHandler { appel, resultat -> chiffrement.traiter(appel, resultat) }

        // Marque et modèle exacts de l'appareil (« samsung SM-A515F ») : le
        // filigrane d'un document sensible les porte (18/10/2026). L'empreinte
        // de build que lit Dart n'en donne qu'une approximation.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL_APPAREIL)
            .setMethodCallHandler { appel, resultat ->
                when (appel.method) {
                    "marqueModele" -> resultat.success("${Build.MANUFACTURER} ${Build.MODEL}")
                    else -> resultat.notImplemented()
                }
            }

        // La copie signée d'un document sensible qui sort de l'application :
        // texte aux quatre bords et métadonnées (PDF, images). Voir
        // SignatureDocument (22/10/2026).
        val signature = SignatureDocument(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL_SIGNATURE)
            .setMethodCallHandler { appel, resultat -> signature.traiter(appel, resultat) }

        // Enregistrement des appels d'agents autorisés. Le détail de la voie
        // (AudioTrackSink sur les pistes locale/distante, et pourquoi pas le
        // MediaRecorder du greffon) vit dans AppelEnregistreur.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL_ENREGISTREMENT)
            .setMethodCallHandler { appel, resultat ->
                when (appel.method) {
                    "demarrer" -> {
                        val callId = appel.argument<String>("callId") ?: ""
                        val localTrackId = appel.argument<String>("localTrackId") ?: ""
                        // ⚠️ `filesDir` et NON `cacheDir` : un enregistrement peut
                        // attendre son dépôt à travers un redémarrage, or Android
                        // vide le cache sous pression de stockage. Le stockage
                        // privé persistant, lui, survit — le nettoyage est fait
                        // par Dart une fois le dépôt confirmé.
                        val dossier = java.io.File(filesDir, "enregistrements").apply { mkdirs() }
                        // Le plugin WebRTC DU MOTEUR DE L'APPEL (celui-ci), seul à
                        // contenir les pistes — pas le singleton statique.
                        val pluginWebrtc = moteurFlutter
                            ?.plugins
                            ?.get(FlutterWebRTCPlugin::class.java) as? FlutterWebRTCPlugin
                        // Jamais laisser une exception remonter : un
                        // enregistrement raté ne doit pas faire échouer un appel.
                        val ok = runCatching {
                            AppelEnregistreur.demarrer(callId, localTrackId, dossier, pluginWebrtc)
                        }.getOrDefault(false)
                        resultat.success(ok)
                    }
                    "attacherDistant" -> {
                        val remoteTrackId = appel.argument<String>("remoteTrackId") ?: ""
                        runCatching { AppelEnregistreur.attacherDistant(remoteTrackId) }
                        resultat.success(true)
                    }
                    "arreter" -> {
                        val chemins = runCatching { AppelEnregistreur.arreter() }.getOrNull()
                        resultat.success(chemins)
                    }
                    "abandonner" -> {
                        runCatching { AppelEnregistreur.abandonner() }
                        resultat.success(true)
                    }
                    else -> resultat.notImplemented()
                }
            }

        /*
         * COMPRESSION VIDÉO AVEC UN DÉBIT IMPOSÉ — alignement sur le web.
         *
         * Le POURQUOI est dans `CompresseurVideo` : le greffon `video_compress`
         * ne sait pas transmettre de débit, et le moteur en choisissait donc un
         * deux fois trop élevé. Ici on ne fait que passer les consignes déjà
         * calculées par Dart et renvoyer l'avancement.
         *
         * ⚠️ RIEN N'EST DÉCIDÉ ICI. Les dimensions et le débit arrivent tout
         * faits : la règle est celle du web, et elle vit en un seul endroit
         * (`core/compression_video.dart`).
         */
        val canalCompression =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL_COMPRESSION_VIDEO)
        canalCompression.setMethodCallHandler { appel, resultat ->
            when (appel.method) {
                "compresser" -> {
                    val chemin = appel.argument<String>("chemin") ?: ""
                    val bordCourt = appel.argument<Int>("bordCourt") ?: 0
                    val bordLong = appel.argument<Int>("bordLong") ?: 0
                    val debit = (appel.argument<Int>("debit") ?: 0).toLong()
                    if (chemin.isEmpty() || bordCourt <= 0 || bordLong <= 0 || debit <= 0) {
                        resultat.success(null)
                    } else {
                        var dernierPourcent = -1
                        CompresseurVideo.compresser(
                            contexte = applicationContext,
                            chemin = chemin,
                            bordCourt = bordCourt,
                            bordLong = bordLong,
                            debit = debit,
                            // Un `invokeMethod` par pour cent, pas par image :
                            // Dart n'affiche que des entiers, et le canal n'a
                            // pas à porter cent fois la même valeur.
                            surProgression = { avancement ->
                                val pourcent = (avancement * 100).toInt()
                                if (pourcent != dernierPourcent) {
                                    dernierPourcent = pourcent
                                    canalCompression.invokeMethod("progression", avancement)
                                }
                            },
                            surFin = { produit -> resultat.success(produit) },
                        )
                    }
                }
                // « Annuler » sur la bulle « Compression… » (21/11/2026).
                "annuler" -> {
                    CompresseurVideo.annuler()
                    resultat.success(null)
                }
                else -> resultat.notImplemented()
            }
        }
    }

    /** Verrou de proximité, tenu pendant un appel audio à l'écouteur. */
    private var verrouProximite: PowerManager.WakeLock? = null

    /**
     * Éteint l'écran quand le capteur de proximité est couvert, et le rallume
     * quand on écarte le téléphone.
     *
     * ⚠️ L'INTÉRÊT N'EST PAS L'ÉCRAN NOIR, C'EST LE TACTILE. Tant que ce verrou
     * est tenu et le capteur couvert, Android IGNORE les touches : c'est ce qui
     * empêche la joue de raccrocher. Un écran simplement masqué par
     * l'application continuerait, lui, de recevoir les appuis.
     *
     * Le verrou n'est jamais compté en références (`setReferenceCounted(false)`)
     * : on veut qu'un relâchement suffise, quel que soit le nombre de demandes
     * qui l'ont précédé.
     */
    private fun reglerCapteurProximite(actif: Boolean) {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        if (pm == null) {
            Log.w(TAG_PROX, "PowerManager indisponible")
            return
        }
        Log.d(TAG_PROX, "reglerCapteurProximite(actif=$actif)")
        if (actif) {
            if (verrouProximite?.isHeld == true) {
                Log.d(TAG_PROX, "verrou deja tenu")
                return
            }
            // Beaucoup d'appareils d'entrée de gamme n'ont pas de capteur de
            // proximité. Le verrou serait alors accordé sans jamais rien faire :
            // autant ne pas le prendre, et laisser l'écran allumé comme avant.
            val supporte =
                pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)
            Log.d(TAG_PROX, "isWakeLockLevelSupported=$supporte")
            if (!supporte) return
            verrouProximite = pm.newWakeLock(
                PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK,
                "alanya:proximite_appel",
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
            Log.d(TAG_PROX, "verrou ACQUIS (isHeld=${verrouProximite?.isHeld})")
        } else {
            verrouProximite?.let { if (it.isHeld) it.release() }
            verrouProximite = null
            Log.d(TAG_PROX, "verrou RELACHE")
        }
    }

    /**
     * Filet de sécurité : un verrou de proximité oublié laisserait l'écran
     * s'éteindre hors de tout appel, sans que rien ne le rallume depuis
     * l'application — celle-ci n'existant plus.
     */
    // La détection de capture ne vaut qu'au premier plan : Android 14 l'exige
    // pour son rappel, et une capture prise ailleurs ne concerne personne ici.
    override fun onStart() {
        super.onStart()
        detecteurCapture?.demarrer()
        // Service d'appel demandé pendant que l'application était hors de
        // l'écran : on le démarre maintenant qu'elle est revenue.
        serviceAppelEnAttente?.let {
            serviceAppelEnAttente = null
            demarrerServiceAppel(it)
        }
    }

    /** Service d'appel demandé hors de l'écran, démarré au retour (voir onStart). */
    private var serviceAppelEnAttente: Intent? = null

    private fun demarrerServiceAppel(i: Intent) {
        // startForegroundService à partir d'Android 8 : le service doit alors
        // appeler startForeground() dans les 5 s. Un refus du système
        // (ForegroundServiceStartNotAllowedException) ne doit pas fermer
        // l'application : l'appel continue, simplement moins protégé.
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(i)
            } else {
                startService(i)
            }
        } catch (e: Exception) {
            Log.w("MainActivity", "service d'appel refusé par le système", e)
        }
    }

    override fun onStop() {
        detecteurCapture?.arreter()
        super.onStop()
    }

    override fun onDestroy() {
        runCatching { reglerCapteurProximite(false) }
        PipBridge.detach()
        partageEcran?.detacher()
        partageEcran = null
        super.onDestroy()
    }

    // Bouton Accueil pendant un appel video : la fenetre flottante s'ouvre.
    override fun onUserLeaveHint() {
        PipBridge.onUserLeaveHint(this)
        super.onUserLeaveHint()
    }

    // Flutter ne peut pas le deduire du cycle de vie : dans la fenetre,
    // l'activite est en pause tout en restant visible.
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        PipBridge.notifierChangement(isInPictureInPictureMode)
    }

    private fun afficherParDessusVerrouillage(actif: Boolean) {
        runOnUiThread {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(actif)
                setTurnScreenOn(actif)
                if (actif) {
                    // Écarte l'écran de verrouillage quand il n'a pas de code.
                    // Avec un code, Android le laisse en place : on ne contourne
                    // pas une protection, on se contente de s'afficher par-dessus.
                    val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                    keyguard?.requestDismissKeyguard(this, null)
                }
            } else {
                // Avant Android 8.1, les mêmes effets passent par des drapeaux de
                // fenêtre. Ils sont dépréciés depuis, d'où les deux chemins.
                @Suppress("DEPRECATION")
                val drapeaux = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
                if (actif) {
                    window.addFlags(drapeaux)
                } else {
                    window.clearFlags(drapeaux)
                }
            }
        }
    }
}
