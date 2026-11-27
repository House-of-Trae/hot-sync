import 'dart:io' show Platform;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'api.dart';
import 'auth.dart';
import 'lock.dart';
import 'models.dart';
import 'screens/home.dart';
import 'screens/settings.dart';
import 'screens/sign_in.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HotSyncApp());
}

class HotSyncApp extends StatelessWidget {
  const HotSyncApp({super.key});
  @override
  Widget build(BuildContext context) =>
      MaterialApp(title: 'HoT Sync', theme: Brand.dark(), darkTheme: Brand.dark(), debugShowCheckedModeBanner: false, home: const Root());
}

enum Stage { starting, signedOut, locked, ready }

class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> with WidgetsBindingObserver {
  final auth = AuthService();
  final lock = AppLock();
  late Api api;
  String version = '';
  Stage stage = Stage.starting;
  Summary? summary;
  String? error, signInError, deviceName, role, name;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); super.dispose(); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) lock.backgrounded();
    if (s == AppLifecycleState.resumed && stage == Stage.ready && lock.needsUnlockOnResume()) {
      setState(() => stage = Stage.locked);
      _unlock();
    }
  }

  Future<void> _start() async {
    final info = await PackageInfo.fromPlatform();
    version = info.version;
    api = Api(auth, appVersion: version);
    deviceName = await _deviceName();
    if (await auth.isSignedIn && await auth.deviceId != null) {
      setState(() => stage = Stage.locked);
      await _unlock();
    } else {
      setState(() => stage = Stage.signedOut);
    }
  }

  Future<String> _deviceName() async {
    try {
      if (Platform.isAndroid) { final a = await DeviceInfoPlugin().androidInfo; return '${a.manufacturer} ${a.model}'.trim(); }
    } catch (_) {}
    return 'Phone';
  }

  Future<void> _unlock() async {
    if (await lock.unlock()) {
      setState(() => stage = Stage.ready);
      _load();
    }
  }

  Future<void> _signIn() async {
    setState(() { busy = true; signInError = null; });
    try {
      await auth.signIn();
      await api.registerDevice(name: deviceName ?? 'Phone', platform: Platform.isAndroid ? 'android' : '');
      setState(() => stage = Stage.ready);
      _load();
    } catch (e) {
      await auth.signOutLocal();
      setState(() => signInError = e is SignedOut || e is ApiError ? e.toString() : 'Sign-in was cancelled or failed. Try again.');
    } finally {
      setState(() => busy = false);
    }
  }

  Future<void> _load() async {
    try {
      final s = await api.summary();
      final me = await api.me();
      setState(() {
        summary = s; error = null;
        role = (me['user'] as Map?)?['role']?.toString();
        name = (me['user'] as Map?)?['name']?.toString();
        deviceName = (me['device'] as Map?)?['name']?.toString() ?? deviceName;
      });
    } on SignedOut catch (e) {
      setState(() { stage = Stage.signedOut; signInError = e.message; summary = null; });
    } catch (e) {
      setState(() => error = e is ApiError ? e.message : 'Can\'t reach PrivateNexus right now. Pull down to try again.');
    }
  }

  Future<void> _signOut() async {
    await api.removeThisDevice();
    await auth.signOutLocal();
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() { stage = Stage.signedOut; summary = null; signInError = null; });
  }

  @override
  Widget build(BuildContext context) {
    switch (stage) {
      case Stage.starting:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case Stage.signedOut:
        return SignInScreen(onSignIn: _signIn, error: signInError, busy: busy);
      case Stage.locked:
        return Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.lock_outline, size: 48, color: Brand.muted),
          const SizedBox(height: 16),
          FilledButton(onPressed: _unlock, child: const Text('Unlock')),
        ])));
      case Stage.ready:
        return HomeScreen(summary: summary, error: error, onRefresh: _load, onSettings: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => SettingsScreen(name: name, role: role, deviceName: deviceName, appVersion: version, onSignOut: _signOut))));
    }
  }
}
