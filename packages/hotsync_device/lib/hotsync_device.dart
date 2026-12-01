import 'package:flutter/services.dart';

/// HoT Sync device readers (Android). Each call needs its permission (asked by the app first).
class HotsyncDevice {
  /// App-private storage (folder backup index; phase 2b).
  static Future<String> filesDir() async => (await _ch.invokeMethod<String>('filesDir'))!;

  static const _ch = MethodChannel('hotsync_device');
  static Future<List<Map>> sms() async => ((await _ch.invokeMethod<List>('sms')) ?? []).cast<Map>();
  static Future<List<Map>> mms() async => ((await _ch.invokeMethod<List>('mms')) ?? []).cast<Map>();
  static Future<List<Map>> calls() async => ((await _ch.invokeMethod<List>('calls')) ?? []).cast<Map>();
  static Future<Map> contactsVcf() async => (await _ch.invokeMethod<Map>('contactsVcf')) ?? {};
  static Future<Map> calendarIcs() async => (await _ch.invokeMethod<Map>('calendarIcs')) ?? {};
  static Future<List<Map>> apps() async => ((await _ch.invokeMethod<List>('apps')) ?? []).cast<Map>();

  // --- phase 3: restore ---
  static Future<bool> isDefaultSms() async => (await _ch.invokeMethod<bool>('isDefaultSms')) ?? false;
  /// Asks Android to make HoT Sync the default SMS app (needed to write messages). Returns whether it now is.
  static Future<bool> requestDefaultSms() async => (await _ch.invokeMethod<bool>('requestDefaultSms')) ?? false;
  /// Opens Android's default-apps settings (to switch messages back to the usual app).
  static Future<void> openDefaultApps() => _ch.invokeMethod('openDefaultApps');
  static Future<Map> insertSms(List<Map> rows) async => (await _ch.invokeMethod<Map>('insertSms', {'rows': rows})) ?? {};
  static Future<Map> insertCalls(List<Map> rows) async => (await _ch.invokeMethod<Map>('insertCalls', {'rows': rows})) ?? {};
  static Future<Map> insertEvents(List<Map> rows) async => (await _ch.invokeMethod<Map>('insertEvents', {'rows': rows})) ?? {};
  /// Opens `files/restore/<name>` (.vcf) in the Contacts app for import.
  static Future<void> openVcf(String name) => _ch.invokeMethod('openVcf', {'name': name});
  static Future<void> openStore(String package) => _ch.invokeMethod('openStore', {'package': package});
  // --- 0.6.0: panic button (PanicKit) ---
  static Future<Map> panicState() async => (await _ch.invokeMethod<Map>('panicState')) ?? {};
  static Future<void> panicConsumeTrigger() => _ch.invokeMethod('panicConsumeTrigger');
  static Future<bool> panicConnect(String package) async => (await _ch.invokeMethod<bool>('panicConnect', {'package': package})) ?? false;
  static Future<void> panicDeclineConnect() => _ch.invokeMethod('panicDeclineConnect');
  static Future<void> panicDisconnect() => _ch.invokeMethod('panicDisconnect');
  static Future<String?> appLabel(String package) => _ch.invokeMethod<String>('appLabel', {'package': package});
  static Future<Set<String>> installed(List<String> packages) async =>
      ((await _ch.invokeMethod<List>('installed', {'packages': packages})) ?? []).cast<String>().toSet();
}
