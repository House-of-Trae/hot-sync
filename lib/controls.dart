import 'package:flutter/material.dart';
import 'api.dart';
import 'auth.dart';
import 'lock.dart';
import 'theme.dart';

/// Every control in the app goes through here: say exactly what will happen, ask for the fingerprint (always, even
/// with the app lock off), run PN's own route, show PN's answer. PN decides; the app never pretends it worked.
class Controls {
  Controls(this.api, this.lock, {required this.onChanged, required this.onSignedOut});
  final Api api;
  final AppLock lock;
  final Future<void> Function() onChanged;
  final void Function(String) onSignedOut;

  Future<void> run(BuildContext context, {required String title, required String body, required String confirm,
      bool danger = false, required Future<String> Function() action}) async {
    final go = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(title), content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, true),
            child: Text(confirm, style: TextStyle(color: danger ? Brand.red : Brand.blueLight, fontWeight: FontWeight.w600))),
      ],
    ));
    if (go != true || !context.mounted) return;
    final confirmed = await lock.unlock(reason: 'Confirm: $title');
    if (!context.mounted) return;
    if (!confirmed) { _say(context, 'Not confirmed -- nothing was done.'); return; }
    try {
      final msg = await action();
      if (context.mounted) _say(context, msg);
      await onChanged();
    } on SignedOut catch (e) {
      onSignedOut(e.message);
    } catch (e) {
      if (context.mounted) _say(context, e is ApiError ? e.message : 'PrivateNexus could not be reached. Nothing may have happened -- check before retrying.', error: true);
    }
  }

  void _say(BuildContext context, String msg, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg), backgroundColor: error ? Brand.red : Brand.slate, behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 5)));
}
