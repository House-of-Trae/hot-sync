package net.privatenexus.hotsync_device

import android.app.Activity
import android.app.role.RoleManager
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Intent
import android.provider.Settings
import android.provider.Telephony
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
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
class HotsyncDevicePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware, PluginRegistry.ActivityResultListener {
  private var activity: Activity? = null
  private var actBinding: ActivityPluginBinding? = null
  private var pendingRole: MethodChannel.Result? = null
  private val roleReq = 0x4853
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

  // --- activity (needed for the default-SMS request and for opening other apps) ---
  override fun onAttachedToActivity(b: ActivityPluginBinding) { activity = b.activity; actBinding = b; b.addActivityResultListener(this) }
  override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
  override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)
  override fun onDetachedFromActivity() { actBinding?.removeActivityResultListener(this); activity = null; actBinding = null }
  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
    if (requestCode != roleReq) return false
    pendingRole?.success(isDefaultSms()); pendingRole = null
    return true
  }

  private fun appLabel(pkg: String): String = try {
    ctx.packageManager.getApplicationLabel(ctx.packageManager.getApplicationInfo(pkg, 0)).toString()
  } catch (e: PackageManager.NameNotFoundException) { pkg }

  private fun isDefaultSms() = Telephony.Sms.getDefaultSmsPackage(ctx) == ctx.packageName

  /** Phase 3: things that must run on the main thread / need the activity. Returns true when handled. */
  private fun onMain(call: MethodCall, result: MethodChannel.Result): Boolean {
    when (call.method) {
      // --- 0.6.0: panic button (PanicResponderActivity writes, the app reads and confirms) ---
      "panicState" -> {
        val p = ctx.getSharedPreferences(PanicResponderActivity.PREFS, Context.MODE_PRIVATE)
        val trig = p.getString("trigger_package", null)
        result.success(mapOf(
          "pendingTriggerAt" to p.getLong("pending_trigger_at", 0L), "pendingConnect" to p.getString("pending_connect", null),
          "trigger" to trig, "triggerLabel" to trig?.let { appLabel(it) },
          "ignoredFrom" to p.getString("ignored_from", null), "ignoredAt" to p.getLong("ignored_at", 0L)))
      }
      "panicConsumeTrigger" -> { ctx.getSharedPreferences(PanicResponderActivity.PREFS, Context.MODE_PRIVATE).edit().remove("pending_trigger_at").apply(); result.success(true) }
      "panicConnect" -> {   // the user said yes to "Allow <app> to trigger panic?"
        val p = ctx.getSharedPreferences(PanicResponderActivity.PREFS, Context.MODE_PRIVATE)
        val pkg = call.argument<String>("package")
        if (pkg != null && pkg == p.getString("pending_connect", null)) p.edit().putString("trigger_package", pkg).remove("pending_connect").apply()
        result.success(pkg != null && p.getString("trigger_package", null) == pkg)
      }
      "panicDeclineConnect" -> { ctx.getSharedPreferences(PanicResponderActivity.PREFS, Context.MODE_PRIVATE).edit().remove("pending_connect").apply(); result.success(true) }
      "panicDisconnect" -> { ctx.getSharedPreferences(PanicResponderActivity.PREFS, Context.MODE_PRIVATE).edit().remove("trigger_package").apply(); result.success(true) }
      "appLabel" -> result.success(call.argument<String>("package")?.let { appLabel(it) })
      "isDefaultSms" -> result.success(isDefaultSms())
      "requestDefaultSms" -> {
        val a = activity ?: return result.error("no_activity", "open the app first", null).let { true }
        if (isDefaultSms()) return result.success(true).let { true }
        pendingRole = result
        val i = if (Build.VERSION.SDK_INT >= 29) a.getSystemService(RoleManager::class.java).createRequestRoleIntent(RoleManager.ROLE_SMS)
                else Intent(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT).putExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME, ctx.packageName)
        a.startActivityForResult(i, roleReq)
      }
      "openDefaultApps" -> { start(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)); result.success(true) }
      "openVcf" -> {
        // Hands the restored contacts to the Contacts app ("Import contacts?"), which saves them to the account you pick.
        val uri = Uri.parse("content://${ctx.packageName}.restore/${Uri.encode(call.argument<String>("name")!!)}")
        start(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "text/x-vcard").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        result.success(true)
      }
      "openStore" -> {
        val pkg = call.argument<String>("package")!!
        try { start(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pkg"))) }
        catch (_: Exception) { start(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pkg"))) }
        result.success(true)
      }
      else -> return false
    }
    return true
  }

  private fun start(i: Intent) {
    val a = activity
    if (a != null) a.startActivity(i) else ctx.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    if (onMain(call, result)) return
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
          "insertSms" -> insertSms(call.argument<List<Map<String, Any?>>>("rows")!!)
          "insertCalls" -> insertCalls(call.argument<List<Map<String, Any?>>>("rows")!!)
          "insertEvents" -> insertEvents(call.argument<List<Map<String, Any?>>>("rows")!!)
          "installed" -> call.argument<List<String>>("packages")!!.filter { installed(it) }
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

  // ---------------- Phase 3: restore (2026-11-28) ----------------
  private fun cv(m: Map<String, Any?>, keys: List<String>) = ContentValues().apply {
    for (k in keys) when (val v = m[k]) {
      null -> {}
      is Int -> put(k, v.toLong()); is Long -> put(k, v); is Double -> put(k, v); is Boolean -> put(k, if (v) 1 else 0)
      else -> put(k, v.toString())
    }
  }
  private fun long(v: Any?): Long? = (v as? Number)?.toLong() ?: v?.toString()?.toLongOrNull()

  /** SMS back into the system store. Only works while HoT Sync is the default SMS app. Skips messages already there. */
  private fun insertSms(rows: List<Map<String, Any?>>): Map<String, Int> {
    if (!isDefaultSms()) throw SecurityException("HoT Sync must be the default SMS app while messages are restored")
    val have = HashSet<String>()
    rows(Uri.parse("content://sms"), arrayOf("address", "date", "type")).forEach { have.add("${it["date"]}|${it["address"]}|${it["type"]}") }
    val add = rows.filter { long(it["date"]) != null && have.add("${long(it["date"])}|${it["address"]}|${long(it["type"])}") }
        .map { cv(it, listOf("address", "body", "date", "date_sent", "read", "seen", "type", "status", "subject", "locked", "service_center")).apply { put("seen", 1) } }
    var n = 0
    for (chunk in add.chunked(200)) n += cr.bulkInsert(Uri.parse("content://sms"), chunk.toTypedArray())
    return mapOf("inserted" to n, "skipped" to rows.size - add.size)
  }

  private fun insertCalls(rows: List<Map<String, Any?>>): Map<String, Int> {
    val have = HashSet<String>()
    rows(CallLog.Calls.CONTENT_URI, arrayOf(CallLog.Calls.NUMBER, CallLog.Calls.DATE)).forEach { have.add("${it[CallLog.Calls.DATE]}|${it[CallLog.Calls.NUMBER]}") }
    val add = rows.filter { long(it[CallLog.Calls.DATE]) != null && have.add("${long(it[CallLog.Calls.DATE])}|${it[CallLog.Calls.NUMBER]}") }
        .map { cv(it, listOf(CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME, CallLog.Calls.DATE, CallLog.Calls.DURATION, CallLog.Calls.TYPE,
                             CallLog.Calls.COUNTRY_ISO, CallLog.Calls.GEOCODED_LOCATION)).apply { put(CallLog.Calls.NEW, 0) } }
    var n = 0
    for (chunk in add.chunked(200)) n += cr.bulkInsert(CallLog.Calls.CONTENT_URI, chunk.toTypedArray())
    return mapOf("inserted" to n, "skipped" to rows.size - add.size)
  }

  /** Events into a phone-only calendar "Restored (HoT Sync)" (made on first use), skipping UIDs already in it. */
  private fun insertEvents(rows: List<Map<String, Any?>>): Map<String, Any> {
    val acct = "HoT Sync"
    val calUri = CalendarContract.Calendars.CONTENT_URI.buildUpon()
        .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
        .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_NAME, acct)
        .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL).build()
    val calId = rows(CalendarContract.Calendars.CONTENT_URI, arrayOf(CalendarContract.Calendars._ID),
        "${CalendarContract.Calendars.ACCOUNT_NAME} = ? AND ${CalendarContract.Calendars.ACCOUNT_TYPE} = ?",
        arrayOf(acct, CalendarContract.ACCOUNT_TYPE_LOCAL)).firstOrNull()?.get(CalendarContract.Calendars._ID) as Long?
      ?: cr.insert(calUri, ContentValues().apply {
          put(CalendarContract.Calendars.ACCOUNT_NAME, acct); put(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
          put(CalendarContract.Calendars.NAME, "hotsync-restored"); put(CalendarContract.Calendars.CALENDAR_DISPLAY_NAME, "Restored (HoT Sync)")
          put(CalendarContract.Calendars.CALENDAR_COLOR, 0xFF3B82F6.toInt()); put(CalendarContract.Calendars.OWNER_ACCOUNT, acct)
          put(CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL, CalendarContract.Calendars.CAL_ACCESS_OWNER)
          put(CalendarContract.Calendars.VISIBLE, 1); put(CalendarContract.Calendars.SYNC_EVENTS, 1)
          put(CalendarContract.Calendars.CALENDAR_TIME_ZONE, "UTC")
        })!!.lastPathSegment!!.toLong()
    val have = HashSet<String>()
    rows(CalendarContract.Events.CONTENT_URI, arrayOf(CalendarContract.Events.UID_2445), "${CalendarContract.Events.CALENDAR_ID} = ?", arrayOf(calId.toString()))
        .forEach { (it[CalendarContract.Events.UID_2445] as String?)?.let(have::add) }
    var n = 0; var skipped = 0
    for (e in rows) {
      val uid = e["uid"]?.toString()
      if (uid != null && !have.add(uid)) { skipped++; continue }
      val v = ContentValues().apply {
        put(CalendarContract.Events.CALENDAR_ID, calId)
        put(CalendarContract.Events.TITLE, e["title"]?.toString() ?: "")
        e["description"]?.let { put(CalendarContract.Events.DESCRIPTION, it.toString()) }
        e["location"]?.let { put(CalendarContract.Events.EVENT_LOCATION, it.toString()) }
        put(CalendarContract.Events.DTSTART, long(e["start"])!!)
        val rrule = e["rrule"]?.toString()
        if (rrule != null) { put(CalendarContract.Events.RRULE, rrule); put(CalendarContract.Events.DURATION, e["duration"]?.toString() ?: "P3600S") }
        else long(e["end"])?.let { put(CalendarContract.Events.DTEND, it) } ?: put(CalendarContract.Events.DURATION, e["duration"]?.toString() ?: "P3600S")
        put(CalendarContract.Events.ALL_DAY, if (e["allDay"] == true) 1 else 0)
        put(CalendarContract.Events.EVENT_TIMEZONE, "UTC")
        uid?.let { put(CalendarContract.Events.UID_2445, it) }
      }
      try { cr.insert(CalendarContract.Events.CONTENT_URI, v); n++ } catch (_: Exception) { skipped++ }
    }
    return mapOf("inserted" to n, "skipped" to skipped, "calendar" to "Restored (HoT Sync)")
  }

  private fun installed(pkg: String) = try {
    @Suppress("DEPRECATION")
    if (Build.VERSION.SDK_INT >= 33) ctx.packageManager.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0)) else ctx.packageManager.getPackageInfo(pkg, 0)
    true
  } catch (_: Exception) { false }
}
