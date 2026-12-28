package com.alanya237.work

import android.content.Intent
import android.hardware.display.VirtualDisplay
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * PARTAGE D'ECRAN DEPUIS LE TELEPHONE (28/12/2026), en reunion video.
 * Canal : `alanya/partage_ecran`.
 *
 * La capture elle-meme est faite par le module WebRTC (`getDisplayMedia`). Ce
 * pont ajoute les trois choses qu'il ne fait pas :
 *
 *  - `demarrerService` : Android refuse la capture tant qu'un service de type
 *    `mediaProjection` ne tourne pas, et n'accepte ce service qu'APRES l'accord
 *    de l'utilisateur. L'ordre est donc : accord, service, capture ;
 *  - `suivre` : l'utilisateur peut arreter le partage depuis la barre d'etat
 *    d'Android, ou verrouiller le telephone. Le module ignore cet arret : les
 *    autres resteraient devant une image figee. On previent Flutter (`arrete`) ;
 *  - `rafraichir` : un ecran immobile ne produit AUCUNE image. Quelqu'un qui
 *    entre a ce moment ne verrait rien, et une ligne muette finit refusee par
 *    le relais. On redemande donc une image au systeme.
 *
 * Le module garde sa capture pour lui : on la lit par reflexion. Ses classes
 * sont conservees telles quelles par ses propres regles R8. Si une version du
 * module change ces noms, le partage marche encore, sans ces deux secours.
 */
class PartageEcranBridge(private val moteur: FlutterEngine, private val activite: MainActivity) {
    private companion object {
        const val TAG = "PartageEcran"
        const val CANAL = "alanya/partage_ecran"
    }

    private val principal = Handler(Looper.getMainLooper())
    private val canal = MethodChannel(moteur.dartExecutor.binaryMessenger, CANAL)
    private var capture: Any? = null

    init {
        canal.setMethodCallHandler { appel, resultat ->
            when (appel.method) {
                "demarrerService" -> demarrerService(resultat)
                "suivre" -> resultat.success(suivre(appel.argument<String>("piste")))
                "rafraichir" -> resultat.success(rafraichir())
                "arreter" -> {
                    capture = null
                    if (CallForegroundService.enCours) reglerService(false)
                    resultat.success(true)
                }
                else -> resultat.notImplemented()
            }
        }
    }

    fun detacher() {
        canal.setMethodCallHandler(null)
        CallForegroundService.surPartage = null
        capture = null
    }

    private fun demarrerService(resultat: MethodChannel.Result) {
        var repondu = false
        fun repondre(ok: Boolean) {
            if (repondu) return
            repondu = true
            CallForegroundService.surPartage = null
            resultat.success(ok)
        }
        CallForegroundService.surPartage = { ok -> principal.post { repondre(ok) } }
        if (!reglerService(true)) repondre(false)
        // Le service n'a pas repondu : mieux vaut renoncer que rester en attente.
        principal.postDelayed({ repondre(false) }, 5000)
    }

    private fun reglerService(partage: Boolean): Boolean {
        val i = Intent(activite, CallForegroundService::class.java).apply {
            action = CallForegroundService.ACTION_PARTAGE
            putExtra(CallForegroundService.EXTRA_PARTAGE, partage)
        }
        return try {
            if (partage && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                activite.startForegroundService(i)
            } else {
                activite.startService(i)
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "service refuse", e)
            false
        }
    }

    private fun suivre(piste: String?): Boolean {
        return try {
            val module = moteur.plugins.get(FlutterWebRTCPlugin::class.java) ?: return false
            val appels = champ(module, "methodCallHandler") ?: return false
            val medias = champ(appels, "getUserMediaImpl") ?: return false
            val captures = champ(medias, "mVideoCapturers") as? Map<*, *> ?: return false
            val info = captures[piste] ?: return false
            val c = champ(info, "capturer") ?: return false
            val projection = champ(c, "mediaProjection") as? MediaProjection ?: return false
            projection.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    // Notre propre arret passe aussi par ici : `capture` est
                    // alors deja vide, et Flutter n'a rien a apprendre.
                    if (capture !== c) return
                    capture = null
                    canal.invokeMethod("arrete", null)
                }
            }, principal)
            capture = c
            true
        } catch (e: Exception) {
            Log.w(TAG, "capture introuvable", e)
            false
        }
    }

    /** Rebrancher la surface de l'ecran virtuel fait recomposer une image entiere. */
    private fun rafraichir(): Boolean {
        val c = capture ?: return false
        return try {
            val ecran = champ(c, "virtualDisplay") as? VirtualDisplay ?: return false
            val surface = ecran.surface ?: return false
            ecran.surface = null
            ecran.surface = surface
            true
        } catch (e: Exception) {
            Log.w(TAG, "rafraichissement impossible", e)
            false
        }
    }

    private fun champ(objet: Any, nom: String): Any? {
        var classe: Class<*>? = objet.javaClass
        while (classe != null) {
            try {
                return classe.getDeclaredField(nom).apply { isAccessible = true }.get(objet)
            } catch (_: NoSuchFieldException) {
                classe = classe.superclass
            }
        }
        return null
    }
}
