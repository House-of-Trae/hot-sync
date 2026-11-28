package net.privatenexus.hotsync_device

import android.content.BroadcastReceiver
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.IBinder
import android.os.ParcelFileDescriptor
import android.provider.Telephony
import java.io.File
import java.io.FileNotFoundException

/**
 * Phase 3 support (2026-11-28). Android only lets the DEFAULT SMS app write messages, and an app can only become the
 * default if it has these components. HoT Sync is the default only for the minute a restore takes; while it is, any
 * SMS that arrives is saved straight into the normal inbox so nothing is lost. It never sends anything.
 */
class SmsDeliverReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    if (intent.action != Telephony.Sms.Intents.SMS_DELIVER_ACTION) return
    val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
    if (parts.isEmpty()) return
    val v = ContentValues().apply {
      put(Telephony.Sms.ADDRESS, parts[0].displayOriginatingAddress)
      put(Telephony.Sms.BODY, parts.joinToString("") { it.displayMessageBody ?: "" })
      put(Telephony.Sms.DATE, System.currentTimeMillis())
      put(Telephony.Sms.DATE_SENT, parts[0].timestampMillis)
      put(Telephony.Sms.READ, 0); put(Telephony.Sms.SEEN, 0)
      put(Telephony.Sms.TYPE, Telephony.Sms.MESSAGE_TYPE_INBOX)
    }
    try { context.contentResolver.insert(Telephony.Sms.Inbox.CONTENT_URI, v) } catch (_: Exception) {}
  }
}

/** Required for the SMS role; MMS arriving in the restore minute is left to the messages app's own re-download. */
class MmsDeliverReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {}
}

/** Required for the SMS role ("reply with a message" to a call). HoT Sync doesn't send messages: it does nothing. */
class RespondViaMessageService : android.app.Service() {
  override fun onBind(intent: Intent?): IBinder? = null
  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int { stopSelf(startId); return START_NOT_STICKY }
}

/** Serves restored files from the app's private files/restore folder (read-only) to the Contacts app. */
class RestoreFileProvider : ContentProvider() {
  override fun onCreate() = true
  private fun file(uri: Uri): File {
    val dir = File(context!!.filesDir, "restore").canonicalFile
    val f = File(dir, uri.lastPathSegment ?: "").canonicalFile
    if (f.parentFile != dir || !f.exists()) throw FileNotFoundException(uri.toString())
    return f
  }
  override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
    if (mode != "r") throw SecurityException("read-only")
    return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY)
  }
  override fun getType(uri: Uri) = if (uri.lastPathSegment?.endsWith(".vcf") == true) "text/x-vcard" else "application/octet-stream"
  override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?): Cursor? {
    val f = file(uri)
    return android.database.MatrixCursor(arrayOf(android.provider.OpenableColumns.DISPLAY_NAME, android.provider.OpenableColumns.SIZE)).apply { addRow(arrayOf(f.name, f.length())) }
  }
  override fun insert(uri: Uri, values: ContentValues?): Uri? = null
  override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
  override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
