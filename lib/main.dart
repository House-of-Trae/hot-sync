import 'dart:io' show Platform;
import 'package:device_info_plus/device_info_plus.dart';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'api.dart';
import 'auth.dart';
import 'background.dart';
import 'backup.dart';
import 'controls.dart';
import 'lock.dart';
import 'models.dart';
import 'panic.dart';
import 'platform.dart';
import 'package:hotsync_device/hotsync_device.dart';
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
      MaterialApp(title: 'HoT Sync', theme: Brand.dark(), darkTheme: Brand.dark(), debugShowCheckedModeBanner: false, home: const Root(),
          // Windows: let the mouse drag lists too, so pull-to-refresh works without a touch screen.
          scrollBehavior: const MaterialScrollBehavior().copyWith(dragDevices: PointerDeviceKind.values.toSet()));
}

enum Stage { starting, signedOut, locked, ready, panic }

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
  late PanicService panic;
  PanicOutcome? panicOutcome;
  bool _panicRunning = false, _panicReady = false;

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
    if (s == AppLifecycleState.resumed && _panicReady) _checkPanic();   // 0.6.0: before anything else, the app lock included
    if (lock.promptActive) return;   // our own fingerprint prompt pausing/resuming the app: not the user leaving
    // Android: paused. Windows: minimised is "hidden" (desktop apps never pause).
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) lock.backgrounded();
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
    panic = PanicService(PanicDeps(
      call: ({required bool test}) => api.panic(test: test),
      wipeSignIn: () => auth.signOutLocal(forgetDevice: true),
      wipeNextcloud: () async { await BackupStore.setNextcloud(null); await BackupStore.setPendingLogin(null); },
      wipeBackupKey: BackupStore.deleteKey,
      backupCodeConfirmed: BackupStore.codeConfirmed,
    ));
    _panicReady = Device.android;   // panic button, backups and background jobs are Android-only
    if (_panicReady && await _checkPanic()) return;
    controls = Controls(api, lock, onChanged: _load, onSignedOut: (m) => setState(() { stage = Stage.signedOut; signInError = m; summary = null; }));
    deviceName = await _deviceName();
    deviceId = await auth.deviceId;
    lockOn = await auth.lockEnabled;
    // Keep the daily backup registered (idempotent) once backups are set up.
    if (Device.android) {
      if ((await BackupStore.enabled()).isNotEmpty) { scheduleDailyBackup().catchError((_) {}); }
      flushPendingReport(appVersion: version).catchError((_) {});
    }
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

  /// 0.6.0: a trigger from the connected panic app (left by PanicResponderActivity) runs straight away, without the app
  /// lock; a CONNECT from a panic app asks the user. Returns true when a panic was handled.
  Future<bool> _checkPanic() async {
    Map st;
    try { st = await HotsyncDevice.panicState(); } catch (_) { return false; }
    if ((st['pendingTriggerAt'] as int? ?? 0) > 0 && !_panicRunning) {
      _panicRunning = true;
      await HotsyncDevice.panicConsumeTrigger();
      setState(() { stage = Stage.panic; panicOutcome = null; });
      final o = await panic.run();
      if (!mounted) return true;
      setState(() { panicOutcome = o; summary = null; });
      _panicRunning = false;
      return true;
    }
    final pkg = st['pendingConnect'] as String?;
    if (pkg != null && mounted) {
      final label = await HotsyncDevice.appLabel(pkg) ?? pkg;
      if (!mounted) return false;
      final ok = await showDialog<bool>(context: context, barrierDismissible: false, builder: (c) => AlertDialog(
        title: Text('Let $label trigger a panic?'),
        content: const Text('Only this app will be able to set off HoT Sync\'s panic response. It starts in rehearsal: '
            'a TEST alert only, until you arm it in Settings → Panic button.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')),
                  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Allow'))],
      ));
      if (ok == true) { await HotsyncDevice.panicConnect(pkg); } else { await HotsyncDevice.panicDeclineConnect(); }
    }
    return false;
  }

  Future<String> _deviceName() async {
    try {
      if (Platform.isAndroid) { final a = await DeviceInfoPlugin().androidInfo; return '${a.manufacturer} ${a.model}'.trim(); }
      if (Platform.isWindows) { final w = await DeviceInfoPlugin().windowsInfo; return w.computerName; }
    } catch (_) {}
    return Device.desktop ? 'Computer' : 'Phone';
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
      await api.registerDevice(name: deviceName ?? 'Phone', platform: Device.platform);
      deviceId = await auth.deviceId;
      // 0.1.2: switch the app lock on now, so the user sees it works (Mr. Byrne: "didn't ask me about fingerprint").
      lockAvailable = await lock.available();
      if (!lockAvailable) {
        notice = Device.windows ? 'Windows Hello isn\'t set up, so HoT Sync can\'t be locked. Set it up in Windows Settings → Accounts → Sign-in options.'
                                : 'Your phone has no screen lock, so HoT Sync can\'t be locked. Set one in Android settings.';
      } else if (await lock.unlock(reason: 'Confirm your ${Device.unlockWord} to lock HoT Sync')) {
        await auth.setLockEnabled(true); lockOn = true;
        notice = 'App lock is on: HoT Sync asks for your ${Device.unlockWord} when you open it.';
      } else {
        notice = 'App lock is on. If ${Device.unlockWord} didn\'t work, HoT Sync will ask again next time.';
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
    if (!await lock.unlock(reason: on ? 'Confirm your ${Device.unlockWord} to lock HoT Sync' : 'Confirm it\'s you to turn the app lock off')) return false;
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
      case Stage.panic:
        final o = panicOutcome;
        return Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.all(24), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 24),
            Icon(Icons.warning_amber_rounded, size: 48, color: o?.test == true ? Brand.muted : Brand.red),
            const SizedBox(height: 12),
            Text(o == null ? 'Panic: working…' : o.test ? 'Panic rehearsal done' : 'Panic handled',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            if (o == null) const LinearProgressIndicator() else ...o.lines().map((l) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l))),
            const Spacer(),
            if (o != null) FilledButton(onPressed: () => o.test ? _start() : setState(() { stage = Stage.signedOut; signInError = null; }),
                child: Text(o.test ? 'Back to HoT Sync' : 'Done')),
          ]))));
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
                  lockOn: lockOn, lockAvailable: lockAvailable, onLockChanged: _setLock, panic: panic, controls: controls))))),
          ('Services', Icons.dns_outlined, ServicesScreen(api: api, controls: controls, canOperate: s?.canOperate ?? false)),
          if (Device.android) ('Backup', Icons.backup_outlined, BackupScreen(lock: lock, deviceName: deviceName ?? 'Phone', deviceId: deviceId ?? '', appVersion: version)),
          if (admin) ('Approvals', Icons.fact_check_outlined, ApprovalsScreen(api: api, controls: controls)),
          if (admin) ('Updates', Icons.system_update_alt, UpdatesScreen(api: api, controls: controls)),
        ];
        final i = tab < pages.length ? tab : 0;
        // Wide window (Windows): navigation down the side instead of along the bottom.
        if (MediaQuery.sizeOf(context).width >= 720) {
          return Scaffold(body: Row(children: [
            NavigationRail(
              selectedIndex: i, backgroundColor: Brand.navy, indicatorColor: Brand.blue.withValues(alpha: 0.25),
              labelType: NavigationRailLabelType.all, onDestinationSelected: (n) => setState(() => tab = n),
              destinations: [for (final p in pages) NavigationRailDestination(icon: Icon(p.$2), label: Text(p.$1))],
            ),
            Expanded(child: pages[i].$3),
          ]));
        }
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
