package net.privatenexus.hotsync_device

import android.app.Activity
import android.os.Bundle

/**
 * PanicKit responder (HoT Sync 0.6.0, 2026-12-01). A panic-button app such as Ripple (F-Droid, Guardian Project)
 * sends TRIGGER to its responders; CONNECT/DISCONNECT when the user picks or drops a responder in it.
 *
 * Any app on the phone could send these intents, so a TRIGGER is only acted on when it comes from the ONE panic app
 * the user confirmed inside HoT Sync. The sender is read from getCallingActivity(), which Android fills in itself
 * (the panic app starts us "for result") -- it cannot be faked by the sender. A CONNECT never takes effect on its own:
 * it only asks HoT Sync's UI to show "Allow <app> to trigger panic?".
 *
 * No UI here (Theme.NoDisplay): it records what happened in SharedPreferences, opens HoT Sync, and finishes. The
 * Dart side (lib/panic.dart) reads the flags at start-up and every time the app comes to the front -- before the
 * app lock, so a panic never waits for a fingerprint.
 */
class PanicResponderActivity : Activity() {
  companion object {
    const val TRIGGER = "info.guardianproject.panic.action.TRIGGER"
    const val CONNECT = "info.guardianproject.panic.action.CONNECT"
    const val DISCONNECT = "info.guardianproject.panic.action.DISCONNECT"
    const val PREFS = "hotsync_panic"
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
    val caller = callingActivity?.packageName
    val trusted = prefs.getString("trigger_package", null)
    var open = false
    when (intent?.action) {
      TRIGGER -> if (caller != null && caller == trusted) {
        prefs.edit().putLong("pending_trigger_at", System.currentTimeMillis()).apply(); open = true
      } else {
        prefs.edit().putString("ignored_from", caller ?: "unknown app").putLong("ignored_at", System.currentTimeMillis()).apply()
      }
      CONNECT -> if (caller != null && caller != packageName) {
        prefs.edit().putString("pending_connect", caller).apply(); open = true
      }
      DISCONNECT -> if (caller != null && caller == trusted) prefs.edit().remove("trigger_package").apply()
    }
    setResult(RESULT_OK)
    if (open) packageManager.getLaunchIntentForPackage(packageName)?.let {
      it.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK or android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP)
      startActivity(it)
    }
    finish()
  }
}
