package net.privatenexus.hotsync_device

import android.content.ContentResolver
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.CalendarContract
import android.provider.CallLog
import android.provider.ContactsContract
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import android.os.Handler
import android.os.Looper

/**
 * HoT Sync device readers (phase 2a, 2026-11-27). Read-only: SMS + MMS text, call log, contacts (vCard), calendar
 * (iCalendar), installed apps. Runs work off the main thread. A FlutterPlugin (not code in MainActivity) so the
 * background backup engine (WorkManager) gets it too. Each method needs its Android permission; without it the
 * call fails with "permission" and the app reports that category as not granted.
 */
class HotsyncDevicePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
  private lateinit var channel: MethodChannel
  private lateinit var ctx: Context
  private val pool = Executors.newSingleThreadExecutor()
  private val main = Handler(Looper.getMainLooper())

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    ctx = binding.applicationContext
    channel = MethodChannel(binding.binaryMessenger, "hotsync_device")
    channel.setMethodCallHandler(this)
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) { channel.setMethodCallHandler(null) }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    pool.execute {
      try {
        val out: Any = when (call.method) {
          "sms" -> sms()
          "mms" -> mms()
          "calls" -> calls()
          "contactsVcf" -> contactsVcf()
          "calendarIcs" -> calendarIcs()
          "apps" -> apps()
          "filesDir" -> ctx.filesDir.absolutePath
          else -> { main.post { result.notImplemented() }; return@execute }
        }
        main.post { result.success(out) }
      } catch (e: SecurityException) {
        main.post { result.error("permission", e.message ?: "permission denied", null) }
      } catch (e: Exception) {
        main.post { result.error("failed", "${e.javaClass.simpleName}: ${e.message}", null) }
      }
    }
  }

  private val cr: ContentResolver get() = ctx.contentResolver

  private fun rows(uri: Uri, cols: Array<String>, sel: String? = null, args: Array<String>? = null, order: String? = null): List<Map<String, Any?>> {
    val out = ArrayList<Map<String, Any?>>()
    cr.query(uri, cols, sel, args, order)?.use { c ->
      val idx = cols.map { c.getColumnIndex(it) }
      while (c.moveToNext()) {
        val m = HashMap<String, Any?>()
        cols.forEachIndexed { i, name ->
          val j = idx[i]
          if (j >= 0 && !c.isNull(j)) m[name] = when (c.getType(j)) {
            android.database.Cursor.FIELD_TYPE_INTEGER -> c.getLong(j)
            android.database.Cursor.FIELD_TYPE_FLOAT -> c.getDouble(j)
            android.database.Cursor.FIELD_TYPE_BLOB -> null
            else -> c.getString(j)
          }
        }
        out.add(m)
      }
    }
    return out
  }

  // SMS: every box (inbox, sent, drafts...). type: 1 inbox, 2 sent, 3 draft, 4 outbox, 5 failed, 6 queued.
  private fun sms() = rows(Uri.parse("content://sms"),
      arrayOf("_id", "thread_id", "address", "person", "date", "date_sent", "read", "status", "type", "subject", "body", "service_center", "locked", "seen"),
      order = "date ASC")

  // MMS: text parts and addresses (attachments are not copied in phase 2a).
  private fun mms(): List<Map<String, Any?>> {
    val out = ArrayList<Map<String, Any?>>()
    for (m in rows(Uri.parse("content://mms"), arrayOf("_id", "thread_id", "date", "date_sent", "msg_box", "read", "sub"), order = "date ASC")) {
      val id = m["_id"]?.toString() ?: continue
      val parts = rows(Uri.parse("content://mms/part"), arrayOf("_id", "ct", "text"), "mid = ?", arrayOf(id))
      val addrs = rows(Uri.parse("content://mms/$id/addr"), arrayOf("address", "type"))
      out.add(m + mapOf(
          "text" to parts.filter { it["ct"] == "text/plain" }.mapNotNull { it["text"] as String? }.joinToString("\n"),
          "attachments" to parts.count { it["ct"] != "text/plain" && it["ct"] != "application/smil" },
          "addresses" to addrs))
    }
    return out
  }

  private fun calls() = rows(CallLog.Calls.CONTENT_URI,
      arrayOf(CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME, CallLog.Calls.DATE, CallLog.Calls.DURATION, CallLog.Calls.TYPE,
              CallLog.Calls.NEW, CallLog.Calls.COUNTRY_ISO, CallLog.Calls.GEOCODED_LOCATION),
      order = CallLog.Calls.DATE + " ASC")

  // Contacts as one vCard file, using Android's own exporter (all fields it knows), 100 contacts per request.
  private fun contactsVcf(): Map<String, Any> {
    val keys = rows(ContactsContract.Contacts.CONTENT_URI, arrayOf(ContactsContract.Contacts.LOOKUP_KEY)).mapNotNull { it[ContactsContract.Contacts.LOOKUP_KEY] as String? }
    val sb = StringBuilder()
    for (chunk in keys.chunked(100)) {
      val uri = Uri.withAppendedPath(ContactsContract.Contacts.CONTENT_MULTI_VCARD_URI, Uri.encode(chunk.joinToString(":")))
      cr.openAssetFileDescriptor(uri, "r")?.use { fd -> fd.createInputStream().use { sb.append(it.readBytes().toString(Charsets.UTF_8)) } }
    }
    return mapOf("count" to keys.size, "vcf" to sb.toString())
  }

  // Calendar events (not deleted) of every local/synced calendar, as iCalendar.
  private fun calendarIcs(): Map<String, Any> {
    val ev = rows(CalendarContract.Events.CONTENT_URI, arrayOf(
        CalendarContract.Events._ID, CalendarContract.Events.TITLE, CalendarContract.Events.DESCRIPTION, CalendarContract.Events.EVENT_LOCATION,
        CalendarContract.Events.DTSTART, CalendarContract.Events.DTEND, CalendarContract.Events.DURATION, CalendarContract.Events.ALL_DAY,
        CalendarContract.Events.RRULE, CalendarContract.Events.EVENT_TIMEZONE, CalendarContract.Events.CALENDAR_DISPLAY_NAME,
        CalendarContract.Events.UID_2445), CalendarContract.Events.DELETED + " = 0")
    val utc = SimpleDateFormat("yyyyMMdd'T'HHmmss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
    val day = SimpleDateFormat("yyyyMMdd", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
    fun esc(s: Any?) = (s?.toString() ?: "").replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,").replace("\n", "\\n")
    val sb = StringBuilder("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//House of Trae//HoT Sync//EN\r\n")
    for (e in ev) {
      val allDay = (e[CalendarContract.Events.ALL_DAY] as Long?) == 1L
      val start = e[CalendarContract.Events.DTSTART] as Long? ?: continue
      sb.append("BEGIN:VEVENT\r\n")
      sb.append("UID:").append(esc(e[CalendarContract.Events.UID_2445] ?: "hotsync-${e[CalendarContract.Events._ID]}")).append("\r\n")
      sb.append("DTSTAMP:").append(utc.format(Date())).append("\r\n")
      if (allDay) sb.append("DTSTART;VALUE=DATE:").append(day.format(Date(start))).append("\r\n")
      else sb.append("DTSTART:").append(utc.format(Date(start))).append("\r\n")
      (e[CalendarContract.Events.DTEND] as Long?)?.let { end ->
        if (allDay) sb.append("DTEND;VALUE=DATE:").append(day.format(Date(end))).append("\r\n") else sb.append("DTEND:").append(utc.format(Date(end))).append("\r\n")
      } ?: (e[CalendarContract.Events.DURATION] as String?)?.let { sb.append("DURATION:").append(it).append("\r\n") }
      (e[CalendarContract.Events.RRULE] as String?)?.let { sb.append("RRULE:").append(it).append("\r\n") }
      sb.append("SUMMARY:").append(esc(e[CalendarContract.Events.TITLE])).append("\r\n")
      (e[CalendarContract.Events.EVENT_LOCATION] as String?)?.takeIf { it.isNotBlank() }?.let { sb.append("LOCATION:").append(esc(it)).append("\r\n") }
      (e[CalendarContract.Events.DESCRIPTION] as String?)?.takeIf { it.isNotBlank() }?.let { sb.append("DESCRIPTION:").append(esc(it)).append("\r\n") }
      sb.append("CATEGORIES:").append(esc(e[CalendarContract.Events.CALENDAR_DISPLAY_NAME])).append("\r\n")
      sb.append("END:VEVENT\r\n")
    }
    sb.append("END:VCALENDAR\r\n")
    return mapOf("count" to ev.size, "ics" to sb.toString())
  }

  // Installed apps the user put there (and updated system apps), so a new phone can be set up the same.
  private fun apps(): List<Map<String, Any?>> {
    val pm = ctx.packageManager
    @Suppress("DEPRECATION")
    val pkgs = if (Build.VERSION.SDK_INT >= 33) pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(0)) else pm.getInstalledPackages(0)
    return pkgs.filter { p ->
      val f = p.applicationInfo?.flags ?: 0
      (f and ApplicationInfo.FLAG_SYSTEM) == 0 || (f and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
    }.map { p ->
      @Suppress("DEPRECATION")
      val installer = try { if (Build.VERSION.SDK_INT >= 30) pm.getInstallSourceInfo(p.packageName).installingPackageName else pm.getInstallerPackageName(p.packageName) } catch (_: Exception) { null }
      mapOf("package" to p.packageName, "label" to (p.applicationInfo?.loadLabel(pm)?.toString() ?: p.packageName),
            "version" to p.versionName, "versionCode" to (if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else @Suppress("DEPRECATION") p.versionCode.toLong()),
            "installer" to installer, "firstInstall" to p.firstInstallTime, "lastUpdate" to p.lastUpdateTime)
    }.sortedBy { (it["label"] as String).lowercase() }
  }
}
