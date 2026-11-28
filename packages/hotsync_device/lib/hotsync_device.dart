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
}
