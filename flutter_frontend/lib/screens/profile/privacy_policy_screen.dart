import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';

/// Bump when the policy text changes.
const _effective = '28 November 2026';
const _contactEmail = 'support@vengurlatech.com';

/// Opens the policy from anywhere (login, profile).
void openPrivacyPolicy(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyScreen()));

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final phone = AppTheme.isPhone(context);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: const Text('Privacy Policy'),
        backgroundColor: AppTheme.card,
        foregroundColor: AppTheme.heading,
        elevation: 0,
        scrolledUnderElevation: 0.5,
      ),
      body: SelectionArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                phone ? AppTheme.s16 : AppTheme.s24,
                AppTheme.s16,
                phone ? AppTheme.s16 : AppTheme.s24,
                AppTheme.s48,
              ),
              children: [
                const _Hero(),
                const SizedBox(height: AppTheme.s16),
                const _Glance(),
                const SizedBox(height: AppTheme.s24),
                for (var i = 0; i < _sections.length; i++) ...[
                  _SectionCard(n: i + 1, s: _sections[i]),
                  const SizedBox(height: AppTheme.s12),
                ],
                const SizedBox(height: AppTheme.s12),
                const _Contact(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Content ─────────────────────────────────────────────────────────────────

class _Section {
  const _Section(this.icon, this.title, this.body, {this.bullets = const [], this.rows = const []});
  final IconData icon;
  final String title;
  final String body;
  final List<String> bullets;

  /// (permission, why) pairs, drawn as a small two-line list.
  final List<(String, String)> rows;
}

const _sections = <_Section>[
  _Section(
    Icons.apartment_rounded,
    'Who we are',
    'Checkin Karo is a front-desk app for hotels and lodges, made by Vengurla Tech Pvt. Ltd. '
        'It is used by a property\'s owner and staff to manage rooms, bookings, billing, '
        'the kitchen and bar, and reports. Your property (the "owner") decides what is '
        'recorded about its guests and staff; we process that data for them to run the service.',
  ),
  _Section(
    Icons.inventory_2_outlined,
    'What we collect',
    'Only what the app needs to do its job:',
    bullets: [
      'Staff accounts: name, phone number, email and role. Passwords are stored hashed, never in plain text.',
      'Guest records entered by the desk: name, phone, address, number of guests, and ID-proof details or photos.',
      'Stay and money records: bookings, room and service charges, bills, receipts, expenses and reports.',
      'Photos you choose to take or attach, such as an ID proof or a room.',
      'The property\'s map location, only when you tap "use my current location".',
      'Technical basics needed to keep you signed in: a session token kept in the device\'s secure keystore.',
    ],
  ),
  _Section(
    Icons.tune_rounded,
    'How we use it',
    'To run bookings and billing, show your reports, print and share bills, and keep your '
        'account secure. We do not use it for advertising or profiling, and the app has no '
        'ad or analytics trackers.',
  ),
  _Section(
    Icons.key_rounded,
    'Permissions the app asks for',
    'Each one is requested only when you use the matching feature, and you can refuse or '
        'revoke it in system settings. The app still works without them.',
    rows: [
      ('Camera', 'Photograph a guest\'s ID proof or a room.'),
      ('Location', 'Fill the property\'s map pin from your current position. Never tracked in the background.'),
      ('Bluetooth and nearby devices', 'Find and print to a Bluetooth thermal printer. Not used for location.'),
      ('USB', 'Print to a USB receipt printer.'),
      ('Files and downloads', 'Save or open bills, receipts and Excel reports you download.'),
      ('Internet', 'Talk to the Checkin Karo server.'),
    ],
  ),
  _Section(
    Icons.share_outlined,
    'Who we share it with',
    'We do not sell your data. It is shared only:',
    bullets: [
      'With the property that owns it (its owner and staff, by their roles).',
      'With hosting and infrastructure providers that store it for us, under confidentiality.',
      'With our WhatsApp/SMS delivery provider, only to deliver a booking message, bill link or password-reset code.',
      'With Anthropic (the Claude API), only when staff use the optional ID scan: the ID photos you pick are sent to read the name and ID number. Staff review the result before saving, and a property can turn the feature off.',
      'When you choose to share a bill or message, for example through WhatsApp or the system share sheet.',
      'When the law requires it, such as a valid request from an authority.',
    ],
  ),
  _Section(
    Icons.lock_outline_rounded,
    'How it is protected',
    'Data travels over encrypted HTTPS. The session token is held in the device keystore. '
        'Access inside a property is limited by role. Some desk data is cached on the device '
        'so the app keeps working briefly offline; signing out clears the session. No system '
        'is perfectly secure, so please use a strong password and keep devices locked.',
  ),
  _Section(
    Icons.schedule_rounded,
    'How long we keep it',
    'Records are kept while the property uses Checkin Karo, because bills and registers '
        'often must be retained for accounting and legal reasons. When a property closes its '
        'account, we delete or anonymise its data on request, except what we must keep by law.',
  ),
  _Section(
    Icons.verified_user_outlined,
    'Your choices and rights',
    'You can ask to see, correct, export or delete personal data we hold about you, and to '
        'close an account. Guests should ask the property first; we will help the property act '
        'on the request. Write to the contact below, and we will reply within 30 days.',
  ),
  _Section(
    Icons.child_care_rounded,
    'Children',
    'The app is for hotel and lodge staff and is not meant for children under 18. We do not '
        'knowingly create accounts for them. Guest records may include minors only as the '
        'property enters them for a stay.',
  ),
  _Section(
    Icons.update_rounded,
    'Changes to this policy',
    'If this policy changes, we update the date at the top and, for material changes, tell '
        'you in the app. Continuing to use Checkin Karo after that means you accept the update.',
  ),
];

// ── Pieces ──────────────────────────────────────────────────────────────────

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.rLarge),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.sidebarBrand, AppTheme.accent],
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
            ),
            child: const Icon(Icons.shield_outlined, color: Colors.white, size: 28),
          ),
          const SizedBox(width: AppTheme.s16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Your privacy, plainly',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: AppTheme.s4),
                Text(
                  'Checkin Karo · Effective $_effective',
                  style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Glance extends StatelessWidget {
  const _Glance();

  static const _points = [
    (Icons.block_rounded, 'No ads, no trackers, no selling your data'),
    (Icons.https_rounded, 'Encrypted in transit; session kept in the secure keystore'),
    (Icons.toggle_on_outlined, 'Camera, location and Bluetooth only when you use them'),
    (Icons.delete_outline_rounded, 'Ask us to export or delete your data any time'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s16),
      decoration: BoxDecoration(
        color: AppTheme.sidebarBrandWash,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.sidebarBrandWashEdge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'In short',
            style: TextStyle(
              color: AppTheme.heading,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppTheme.s12),
          for (final (icon, text) in _points)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: AppTheme.accent),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Text(
                      text,
                      style: const TextStyle(color: AppTheme.text, fontSize: 14.5, height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.n, required this.s});
  final int n;
  final _Section s;

  @override
  Widget build(BuildContext context) {
    const body = TextStyle(color: AppTheme.text, fontSize: 15, height: 1.6);
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(AppTheme.s16),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(AppTheme.rMedium),
          border: Border.all(color: AppTheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppTheme.sidebarBrandWash,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(s.icon, size: 20, color: AppTheme.accent),
                ),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Text(
                    '$n. ${s.title}',
                    style: const TextStyle(
                      color: AppTheme.heading,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s12),
            Text(s.body, style: body),
            if (s.bullets.isNotEmpty) ...[
              const SizedBox(height: AppTheme.s8),
              for (final b in s.bullets)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 9, right: 10),
                        child: Icon(Icons.circle, size: 5, color: AppTheme.accent),
                      ),
                      Expanded(child: Text(b, style: body)),
                    ],
                  ),
                ),
            ],
            if (s.rows.isNotEmpty) ...[
              const SizedBox(height: AppTheme.s12),
              for (final (name, why) in s.rows)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: AppTheme.s8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.s12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          color: AppTheme.heading,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(why, style: body.copyWith(fontSize: 14)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Contact extends StatelessWidget {
  const _Contact();

  Future<void> _mail(BuildContext context) async {
    final ok = await launchUrl(
      Uri(scheme: 'mailto', path: _contactEmail, queryParameters: {'subject': 'Checkin Karo privacy'}),
    ).catchError((_) => false);
    if (!ok && context.mounted) {
      await Clipboard.setData(const ClipboardData(text: _contactEmail));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Email address copied')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s16),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Questions or requests?',
            style: TextStyle(color: AppTheme.heading, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppTheme.s8),
          const Text(
            'Vengurla Tech Pvt. Ltd, Vengurla, Maharashtra, India. Write to us to access, '
            'correct or delete your data.',
            style: TextStyle(color: AppTheme.text, fontSize: 15, height: 1.6),
          ),
          const SizedBox(height: AppTheme.s12),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.parse('https://hotel.vengurlatech.com/privacy'),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('Read the full policy online'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: AppTheme.accent,
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => _mail(context),
            icon: const Icon(Icons.mail_outline_rounded, size: 18),
            label: const Text(_contactEmail),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: AppTheme.accent,
              side: const BorderSide(color: AppTheme.sidebarBrandWashEdge),
            ),
          ),
        ],
      ),
    );
  }
}
