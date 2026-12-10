import 'package:flutter/material.dart';

import '../../domain/models/staff_alert.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/format.dart';
import '../theme.dart';

/// Shown once per login to booking staff: rooms where a guest is still in
/// past check-out while the next guest booked into that room is due. Mirrors
/// the web's OverstayConflictsModal.jsx. Bottom sheet on a phone, centred
/// dialog wider up (showAppDialog). Resolves `true` for "Open room chart".
Future<bool?> showOverstayConflicts(BuildContext context, List<OverstayConflict> conflicts) =>
    showAppDialog<bool>(
      context,
      width: 480,
      barrierDismissible: false,
      builder: (_) => _OverstayConflicts(conflicts),
    );

// The property's own calendar (IST), as on the web.
String _isoIst(int addDays) {
  final d = DateTime.now().toUtc().add(Duration(hours: 5, minutes: 30, days: addDays));
  return d.toIso8601String().substring(0, 10);
}

({String chip, String text, Color ink, Color wash}) _arrival(String iso) {
  final today = _isoIst(0);
  final date = formatIsoDate(iso);
  if (iso.compareTo(today) < 0) {
    return (chip: 'Overdue', text: 'Was due $date', ink: AppTheme.danger, wash: const Color(0xFFFDECEA));
  }
  if (iso == today) {
    return (chip: 'Today', text: 'Arriving today, $date', ink: AppTheme.warningInk, wash: AppTheme.warningWash);
  }
  return (
    chip: iso == _isoIst(1) ? 'Tomorrow' : 'Upcoming',
    text: 'Arriving $date',
    ink: AppTheme.accent,
    wash: AppTheme.sidebarBrandWash,
  );
}

class _OverstayConflicts extends StatelessWidget {
  final List<OverstayConflict> conflicts;
  const _OverstayConflicts(this.conflicts);

  @override
  Widget build(BuildContext context) {
    final many = conflicts.length > 1;
    final phone = AppTheme.isPhone(context);
    final buttons = [
      OutlinedButton(
        onPressed: () => Navigator.pop(context, false),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppTheme.heading,
          side: const BorderSide(color: AppTheme.border, width: 1.5),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium)),
        ),
        child: const Text('Later', style: TextStyle(fontWeight: FontWeight.w600)),
      ),
      FilledButton.icon(
        onPressed: () => Navigator.pop(context, true),
        icon: const Icon(Icons.calendar_month_rounded, size: 18),
        label: const Text('Open room chart', style: TextStyle(fontWeight: FontWeight.w600)),
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.accent,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium)),
        ),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTheme.s24, AppTheme.s24, AppTheme.s24, AppTheme.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(color: AppTheme.warningWash, shape: BoxShape.circle),
                child: const Icon(Icons.warning_amber_rounded, color: AppTheme.warningInk, size: 24),
              ),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      many ? '${conflicts.length} rooms needed for new guests' : 'Room needed for a new guest',
                      style: const TextStyle(color: AppTheme.heading, fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppTheme.s4),
                    const Text(
                      'The current guest has not checked out, but the next guest is due. '
                      'Check the guest out, or move the new booking to another room.',
                      style: TextStyle(color: AppTheme.text, fontSize: 13.5, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: conflicts.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppTheme.s8),
              itemBuilder: (_, i) => _ConflictCard(conflicts[i]),
            ),
          ),
          const SizedBox(height: AppTheme.s16),
          if (phone)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [buttons[1], const SizedBox(height: AppTheme.s8), buttons[0]],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [buttons[0], const SizedBox(width: AppTheme.s12), buttons[1]],
            ),
        ],
      ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  final OverstayConflict c;
  const _ConflictCard(this.c);

  @override
  Widget build(BuildContext context) {
    final a = _arrival(c.nextCheckInDate);
    final nights = c.overstayNights;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 64,
              color: AppTheme.sidebarBrandWash,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: AppTheme.s8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'ROOM',
                    style: TextStyle(color: AppTheme.muted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                  ),
                  FittedBox(
                    child: Text(
                      c.roomNumber,
                      style: const TextStyle(color: AppTheme.sidebarBrandInk, fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppTheme.s12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Row(
                      dot: AppTheme.danger,
                      label: 'Still in the room',
                      name: c.guestName,
                      meta: 'Check-out was ${formatIsoDate(c.checkOutDate)} · $nights extra night${nights == 1 ? '' : 's'}',
                    ),
                    const SizedBox(height: AppTheme.s8),
                    _Row(
                      dot: AppTheme.checkedIn,
                      label: 'Booked next',
                      name: c.nextGuestName,
                      meta: a.text,
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: a.wash, borderRadius: BorderRadius.circular(999)),
                        child: Text(a.chip, style: TextStyle(color: a.ink, fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final Color dot;
  final String label, name, meta;
  final Widget? trailing;
  const _Row({required this.dot, required this.label, required this.name, required this.meta, this.trailing});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
      ),
      const SizedBox(width: AppTheme.s8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(),
                style: const TextStyle(color: AppTheme.muted, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppTheme.heading, fontSize: 14.5, fontWeight: FontWeight.w700)),
            Text(meta, style: const TextStyle(color: AppTheme.muted, fontSize: 12.5)),
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: AppTheme.s8), trailing!],
    ],
  );
}
