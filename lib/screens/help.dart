import 'package:flutter/material.dart';
import '../theme.dart';

/// 0.6.0: how-to guides inside the app. Short numbered steps using the app's own button names. Opened from
/// Settings -> How-to guides, or straight at one guide (e.g. the Panic button card's "How to set it up").
class Guide {
  final String id, title, summary;
  final IconData icon;
  final List<String> steps;
  final String? note;
  const Guide(this.id, this.icon, this.title, this.summary, this.steps, {this.note});
}

const guides = <Guide>[
  Guide('start', Icons.flag_outlined, 'Getting started', 'Sign in and lock the app', [
    'Open HoT Sync and press Sign in. Use your PrivateNexus account (the same as on the web).',
    'HoT Sync adds this phone to PrivateNexus. It appears on the web under Admin → Devices.',
    'Confirm your fingerprint when asked: from then on HoT Sync asks for it when you open the app, and again after 2 minutes away.',
    'You see what your PrivateNexus role allows: everyone sees health and alerts, operators can restart, admins also get Approvals and Updates.',
  ]),
  Guide('panic', Icons.warning_amber_rounded, 'Panic button (Ripple)', 'One press: alert, lockdown, phone wiped', [
    'Install Ripple from F-Droid (by Guardian Project).',
    'Open Ripple and choose HoT Sync as a panic responder (an app that reacts to the panic button).',
    'HoT Sync opens and asks "Let Ripple trigger a panic?". Press Allow. No other app can trigger it.',
    'In HoT Sync: Settings → Panic button → Test panic. Check that a TEST alert reaches your phone.',
    'Press the panic button in Ripple. While the card says Rehearsal, this only sends a TEST alert, so you can practise safely.',
    'When you\'re happy, switch it to Armed (it asks for your fingerprint).',
  ], note: 'Armed, one press does this: an alert by SMS; PrivateNexus Lockdown (Hard), which pauses automation and changes '
      'nothing else; this phone removed from PrivateNexus; and HoT Sync signed out, with its keys deleted. No fingerprint '
      'is needed at that moment. Afterwards: clear the lockdown on the web (Lockdown → Clear) and sign in to HoT Sync again.'),
  Guide('backup', Icons.backup_outlined, 'Back up this phone', 'Messages, calls, contacts, calendar, apps, folders', [
    'Open the Backup tab.',
    'Step 1, Connect Nextcloud: sign in to cloud.privatenexus.net in the browser that opens.',
    'Step 2, Save your recovery code: copy it into your password manager (Vaultwarden). Without it, the backups can\'t be read, by anyone.',
    'Step 3, What to back up: tick the categories you want.',
    'Step 4, Folders (optional): choose folders, e.g. Documents. Photos already go to Immich, so you don\'t need them here.',
    'Done: it backs up daily, on Wi-Fi while charging. Back up now runs it straight away.',
  ], note: 'Everything is encrypted on the phone before it leaves. Nextcloud only ever holds scrambled files. If a backup '
      'stops for 3 days, PrivateNexus warns you.'),
  Guide('restore', Icons.restore, 'Restore onto a new phone', 'Bring messages, contacts and the rest back', [
    'Install HoT Sync on the new phone and sign in.',
    'Backup tab → Connect Nextcloud, then I already have a code (from another phone): enter your recovery code.',
    'Press Restore from a backup → Find backups, and choose the old phone.',
    'Messages: Android asks to make HoT Sync the messaging app for the restore. Allow it; afterwards press Switch messages back.',
    'Contacts open in the Contacts app: confirm the import there.',
    'Apps to reinstall lists what the old phone had: tap each to install it.',
  ]),
  Guide('alerts', Icons.notifications_active_outlined, 'Deal with an alert', 'Silence, acknowledge or resolve', [
    'Home shows what needs attention. Pull down to refresh.',
    'Silence: hides a noisy alert for a while (e.g. during planned work). It comes back when the silence ends.',
    'Acknowledge: you have seen it. It stays open so nobody forgets.',
    'Resolve: it\'s fixed. Close it.',
  ]),
  Guide('restart', Icons.restart_alt, 'Restart a service', 'When something is stuck', [
    'Open the Services tab and find the service.',
    'Press the restart icon, then Restart. This needs the operator role.',
    'PrivateNexus checks it first (what else depends on it, how recently it was restarted). Some restarts wait for an admin\'s approval; you\'re told which.',
    'If PrivateNexus warns about a restart, "Restart anyway" may be offered. Overrides are logged.',
  ]),
  Guide('approve', Icons.fact_check_outlined, 'Approvals and app updates (admins)', 'Say yes or no from your phone', [
    'Approvals tab: actions waiting for an admin. Read who asked and why, then press Approve or Reject.',
    'Updates tab: Catalogue apps with a newer version. Press Update; PrivateNexus runs the update and reports the result. Failed updates show here and on the web.',
  ]),
  Guide('lost', Icons.phonelink_erase, 'Lost or stolen phone', 'Lock it out from anywhere', [
    'If you still have the phone, press the panic button (see Panic button).',
    'If you don\'t: on the web, open Admin → Devices and remove the phone. It can\'t reach PrivateNexus any more.',
    'Your backups are encrypted: without the recovery code they can\'t be read. Keep the code in Vaultwarden, not only on the phone.',
  ]),
  Guide('trouble', Icons.help_outline, 'Something isn\'t working', 'Common messages and what to do', [
    '"This device was removed": the phone was removed in PrivateNexus (or by the panic button). Sign in again to add it back.',
    '"Can\'t reach PrivateNexus": check your internet connection. App updates come from our F-Droid repository, which needs Tailscale switched on.',
    '"Your account has no PrivateNexus role yet": ask an admin to give your account a role.',
    'Fingerprint keeps failing: press Unlock to try again. If it still fails, clean the sensor or re-register the fingerprint in Android settings.',
  ]),
];

class HelpScreen extends StatelessWidget {
  final String? open;   // guide id to show expanded
  const HelpScreen({super.key, this.open});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('How-to guides')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          for (final g in guides)
            Card(child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: PageStorageKey(g.id),
                initiallyExpanded: g.id == open,
                leading: Icon(g.icon, color: g.id == 'panic' ? Brand.red : Brand.blue),
                title: Text(g.title),
                subtitle: Text(g.summary, style: const TextStyle(color: Brand.muted, fontSize: 12)),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, s) in g.steps.indexed)
                    Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(width: 22, height: 22, alignment: Alignment.center, margin: const EdgeInsets.only(right: 10, top: 1),
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Brand.line)),
                          child: Text('${i + 1}', style: const TextStyle(fontSize: 11))),
                      Expanded(child: Text(s)),
                    ])),
                  if (g.note != null) Container(
                    margin: const EdgeInsets.only(top: 4), padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Brand.slate, borderRadius: BorderRadius.circular(8), border: Border.all(color: Brand.line)),
                    child: Text(g.note!, style: const TextStyle(fontSize: 13, color: Brand.muted))),
                ],
              ),
            )),
        ]),
      );
}
