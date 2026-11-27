import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../theme.dart';

class SignInScreen extends StatelessWidget {
  final Future<void> Function() onSignIn;
  final String? error;
  final bool busy;
  const SignInScreen({super.key, required this.onSignIn, this.error, this.busy = false});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const Spacer(flex: 2),
              Container(
                width: 88, height: 88, padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Brand.slate, borderRadius: BorderRadius.circular(22), border: Border.all(color: Brand.line)),
                child: SvgPicture.asset('assets/pn-mark.svg'),
              ),
              const SizedBox(height: 20),
              const Wordmark(size: 34),
              const SizedBox(height: 8),
              const Text('HoT Sync', style: TextStyle(color: Brand.muted, letterSpacing: 2.4, fontSize: 13)),
              const Spacer(flex: 2),
              if (error != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Brand.red)),
              ),
              FilledButton(
                onPressed: busy ? null : onSignIn,
                child: busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Sign in with PrivateNexus', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 12),
              const Text('Uses your PrivateNexus account and its two-step sign-in. You see what your account can see.',
                  textAlign: TextAlign.center, style: TextStyle(color: Brand.muted, fontSize: 12)),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}
