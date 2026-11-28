import 'dart:io' show Platform;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'api.dart';
import 'auth.dart';
import 'background.dart';
import 'backup.dart';
import 'controls.dart';
import 'lock.dart';
import 'models.dart';
import 'screens/approvals.dart';
import 'screens/backup_screen.dart';
import 'screens/home.dart';
import 'screens/services.dart';
import 'screens/updates.dart';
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
  late Controls controls;
  int tab = 0;
  String version = '';
  Stage stage = Stage.starting;
  Summary? summary;
  String? error, signInError, deviceName, role, name, notice, deviceId;
  bool busy = false, lockOn = true, lockAvailable = true;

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
    if (lock.promptActive) return;   // our own fingerprint prompt pausing/resuming the app: not the user leaving
    if (s == AppLifecycleState.paused) lock.backgrounded();
    if (s == AppLifecycleState.resumed && stage == Stage.ready && lockOn && lock.needsUnlockOnResume()) {
      setState(() => stage = Stage.locked);
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    } else if (s == AppLifecycleState.resumed && stage == Stage.locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());   // came back to the lock screen: ask again
    }
  }

  Future<void> _start() async {
    final info = await PackageInfo.fromPlatform();
    version = info.version;
    api = Api(auth, appVersion: version);
    controls = Controls(api, lock, onChanged: _load, onSignedOut: (m) => setState(() { stage = Stage.signedOut; signInError = m; summary = null; }));
    deviceName = await _deviceName();
    deviceId = await auth.deviceId;
    lockOn = await auth.lockEnabled;
    // Keep the daily backup registered (idempotent) once backups are set up.
    if ((await BackupStore.enabled()).isNotEmpty) { scheduleDailyBackup().catchError((_) {}); }
    flushPendingReport(appVersion: version).catchError((_) {});
    lockAvailable = await lock.available();
    if (await auth.isSignedIn && await auth.deviceId != null) {
      if (!lockOn) { setState(() => stage = Stage.ready); _load(); return; }
      setState(() => stage = Stage.locked);
      // 0.3.1: ask only once the first frame is on screen (the activity must be up for the fingerprint prompt).
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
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

  Future<void> _unlock({bool manual = false}) async {
    if (stage != Stage.locked || (manual ? lock.busy : lock.promptActive)) return;   // already unlocked, or a prompt is showing / just closed
    if (await lock.unlock() && mounted && stage == Stage.locked) {
      setState(() => stage = Stage.ready);
      _load();
    }
  }

  Future<void> _signIn() async {
    setState(() { busy = true; signInError = null; });
    try {
      await auth.signIn();
      await api.registerDevice(name: deviceName ?? 'Phone', platform: Platform.isAndroid ? 'android' : '');
      deviceId = await auth.deviceId;
      // 0.1.2: switch the app lock on now, so the user sees it works (Mr. Byrne: "didn't ask me about fingerprint").
      lockAvailable = await lock.available();
      if (!lockAvailable) {
        notice = 'Your phone has no screen lock, so HoT Sync can\'t be locked. Set one in Android settings.';
      } else if (await lock.unlock(reason: 'Confirm your fingerprint to lock HoT Sync')) {
        await auth.setLockEnabled(true); lockOn = true;
        notice = 'App lock is on: HoT Sync asks for your fingerprint when you open it.';
      } else {
        notice = 'App lock is on. If the fingerprint didn\'t work, HoT Sync will ask again next time.';
      }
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

  /// Turning the lock off needs the fingerprint first; turning it on just confirms it works.
  Future<bool> _setLock(bool on) async {
    if (!await lock.unlock(reason: on ? 'Confirm your fingerprint to lock HoT Sync' : 'Confirm it\'s you to turn the app lock off')) return false;
    await auth.setLockEnabled(on);
    setState(() => lockOn = on);
    return true;
  }

  Future<void> _signOut() async {
    await api.removeThisDevice();
    await auth.signOutLocal(forgetDevice: true);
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
          FilledButton(onPressed: () => _unlock(manual: true), child: const Text('Unlock')),
        ])));
      case Stage.ready:
        final s = summary;
        final admin = s?.canAdmin ?? false;
        final pages = <(String, IconData, Widget)>[
          ('Home', Icons.dashboard_outlined, HomeScreen(summary: summary, error: error, notice: notice, controls: controls,
              onDismissNotice: () => setState(() => notice = null), onRefresh: _load,
              onSettings: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(
                  name: name, role: role, deviceName: deviceName, appVersion: version, onSignOut: _signOut,
                  lockOn: lockOn, lockAvailable: lockAvailable, onLockChanged: _setLock))))),
          ('Services', Icons.dns_outlined, ServicesScreen(api: api, controls: controls, canOperate: s?.canOperate ?? false)),
          ('Backup', Icons.backup_outlined, BackupScreen(lock: lock, deviceName: deviceName ?? 'Phone', deviceId: deviceId ?? '', appVersion: version)),
          if (admin) ('Approvals', Icons.fact_check_outlined, ApprovalsScreen(api: api, controls: controls)),
          if (admin) ('Updates', Icons.system_update_alt, UpdatesScreen(api: api, controls: controls)),
        ];
        final i = tab < pages.length ? tab : 0;
        return Scaffold(
          body: pages[i].$3,
          bottomNavigationBar: NavigationBar(
            selectedIndex: i, backgroundColor: Brand.navy, indicatorColor: Brand.blue.withValues(alpha: 0.25),
            onDestinationSelected: (n) => setState(() => tab = n),
            destinations: [for (final p in pages) NavigationDestination(icon: Icon(p.$2), label: p.$1)],
          ),
        );
    }
  }
}
