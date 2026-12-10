import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/checkout_policy.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

const _modeLabel = {
  'HOUR_24': '24-hour stays',
  'NIGHT_BASED': 'Night-based stays',
  'CYCLE': 'Fixed check-in / checkout cycle',
  'HYBRID': 'Hybrid: early arrival 24 hours',
};

const _modeNote = {
  'HOUR_24':
      'This property sells a 24-hour cycle, so a stay is due to end 24 hours '
      'per night after the guest actually checked in — arrive at 8pm for two '
      'nights and you are due out at 8pm two days later. Every guest gets '
      'their own deadline, so there is no property-wide checkout time to set.',
  'NIGHT_BASED':
      'This property is night-based, so every stay is due to end at the '
      'checkout time below on the departure date, whatever time the guest '
      'arrived.',
  'CYCLE':
      'This property sells a fixed cycle: rooms are ready from the check-in '
      'time and every stay is due out by the checkout time. Each time a stay '
      'runs past the checkout time it has started another night — a guest '
      'arriving at 2pm and leaving at noon the next day has stayed two '
      'nights, not one night plus a fee.',
  'HYBRID':
      'A guest who arrives before the check-in time gets a full 24 hours from '
      'the moment they arrive — in at 10am, out by 10am the next day. A guest '
      'who arrives at or after the check-in time is due out at the fixed '
      'checkout time the next day.',
};

/// Checkout policy — the same settings page the web dashboard's "Rooms &
/// rates" shows under this name: when a stay is due to end.
class CheckoutPolicyPanel extends ConsumerStatefulWidget {
  const CheckoutPolicyPanel({super.key});

  @override
  ConsumerState<CheckoutPolicyPanel> createState() => _CheckoutPolicyPanelState();
}

class _CheckoutPolicyPanelState extends ConsumerState<CheckoutPolicyPanel> {
  bool _loaded = false;

  late String _checkinMode;
  late TimeOfDay _checkInTime;
  late TimeOfDay _checkOutTime;
  TimeOfDay? _earlyArrivalFrom;
  // No longer edited here (it only fed the late-checkout fee); the stored
  // value is sent back unchanged because the API requires it.
  int _graceMinutes = 0;

  String? _error;
  bool _saved = false;

  void _load(CheckoutPolicy p) {
    _checkinMode = p.checkinMode;
    _checkInTime = _parseTime(p.checkInTime);
    _checkOutTime = _parseTime(p.checkOutTime);
    _earlyArrivalFrom = p.earlyArrivalFrom == null || p.earlyArrivalFrom!.isEmpty
        ? null
        : _parseTime(p.earlyArrivalFrom!);
    _graceMinutes = p.lateGraceMinutes;
    _loaded = true;
  }

  static TimeOfDay _parseTime(String hhmm) {
    final parts = hhmm.split(':');
    final h = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 11;
    final m = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
    return TimeOfDay(hour: h, minute: m);
  }

  static String _fmtTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickTime({required bool checkIn, bool early = false}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: early
          ? (_earlyArrivalFrom ?? const TimeOfDay(hour: 6, minute: 0))
          : (checkIn ? _checkInTime : _checkOutTime),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppTheme.accent,
            onPrimary: Colors.white,
            surface: AppTheme.bg,
            onSurface: AppTheme.heading,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    setState(() {
      if (early) {
        _earlyArrivalFrom = picked;
      } else if (checkIn) {
        _checkInTime = picked;
      } else {
        _checkOutTime = picked;
      }
      _saved = false;
    });
  }

  Future<void> _submit() async {
    final isCycle = _checkinMode == 'CYCLE';
    final isHybrid = _checkinMode == 'HYBRID';
    setState(() => _error = null);
    final ok = await ref.read(roomsViewModelProvider.notifier).saveCheckoutPolicy(
          checkOutTime: _fmtTime(_checkOutTime),
          checkInTime: isCycle || isHybrid ? _fmtTime(_checkInTime) : null,
          earlyArrivalFrom:
              isHybrid && _earlyArrivalFrom != null ? _fmtTime(_earlyArrivalFrom!) : null,
          sendEarlyArrivalFrom: isHybrid,
          lateGraceMinutes: _graceMinutes,
        );
    if (!mounted) return;
    if (ok) {
      setState(() => _saved = true);
    } else {
      setState(() => _error = ref.read(roomsViewModelProvider).error ?? 'Could not save the checkout policy.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(roomsViewModelProvider);
    final policy = state.checkoutPolicy;
    if (policy == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_loaded) _load(policy);

    final submitting = state.submitting;
    final isCycle = _checkinMode == 'CYCLE';
    final isHybrid = _checkinMode == 'HYBRID';

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: AppTheme.formMaxWidth(context)),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppTheme.s12, AppTheme.s8, AppTheme.s12, AppTheme.s24),
          children: [
            NeuCard(
              radius: AppTheme.rLarge,
              padding: const EdgeInsets.all(AppTheme.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Checkout policy',
                    style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'When a stay is due to end here.',
                    style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.3),
                  ),
                  const SizedBox(height: AppTheme.s8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.sidebarBrandWash,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _modeLabel[_checkinMode] ?? _checkinMode,
                          style: const TextStyle(
                            color: AppTheme.sidebarBrandInk,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s12),

            // ── When a stay ends ──────────────────────────────────────────
            _PolicySection(
              icon: Icons.schedule_rounded,
              title: 'When a stay ends',
              note: _modeNote[_checkinMode] ?? '',
              child: _checkinMode == 'HOUR_24'
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.sidebarBrandWash,
                        borderRadius: BorderRadius.circular(AppTheme.rSmall),
                        border: Border.all(color: AppTheme.sidebarBrandWashEdge),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'DUE OUT',
                            style: TextStyle(
                              color: AppTheme.sidebarBrandInk,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Arrival time + 24 hours per night booked',
                            style: TextStyle(
                              color: AppTheme.heading,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    )
                  : isCycle || isHybrid
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _TimeField(
                                    label: 'Check-in from',
                                    time: _checkInTime,
                                    hint: isHybrid
                                        ? 'Arrive before this and you get 24 hours from arrival; at or after it, checkout is the fixed time.'
                                        : 'When rooms are ready.',
                                    onTap: () => _pickTime(checkIn: true),
                                  ),
                                ),
                                const SizedBox(width: AppTheme.s8),
                                Expanded(
                                  child: _TimeField(
                                    label: 'Checkout by',
                                    time: _checkOutTime,
                                    hint: isHybrid
                                        ? 'The fixed checkout for guests who arrive at or after the check-in time.'
                                        : 'Past this starts another night.',
                                    onTap: () => _pickTime(checkIn: false),
                                  ),
                                ),
                              ],
                            ),
                            if (isHybrid) ...[
                              const SizedBox(height: AppTheme.s8),
                              _TimeField(
                                label: 'Early arrival counts from',
                                time: _earlyArrivalFrom,
                                placeholder: 'Any time before check-in',
                                hint:
                                    'Optional. Blank means any time before check-in; set 06:00 and a 3am arrival keeps the fixed checkout instead.',
                                onTap: () => _pickTime(checkIn: false, early: true),
                                onClear: _earlyArrivalFrom == null
                                    ? null
                                    : () => setState(() {
                                          _earlyArrivalFrom = null;
                                          _saved = false;
                                        }),
                              ),
                            ],
                          ],
                        )
                      : _TimeField(
                          label: 'Checkout time',
                          time: _checkOutTime,
                          hint: 'Every stay is due to end at this time on the departure date.',
                          onTap: () => _pickTime(checkIn: false),
                        ),
            ),
            const SizedBox(height: AppTheme.s12),

            if (_error != null) ...[
              const SizedBox(height: AppTheme.s12),
              Text(_error!, style: const TextStyle(color: AppTheme.danger, fontSize: 12)),
            ],

            const SizedBox(height: AppTheme.s12),
            Row(
              children: [
                if (_saved) ...[
                  const Icon(Icons.check_circle_rounded, color: AppTheme.vacant, size: 16),
                  const SizedBox(width: 4),
                  const Text(
                    'Saved',
                    style: TextStyle(color: AppTheme.vacant, fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  const Spacer(),
                ] else
                  const Spacer(),
                SizedBox(
                  width: 160,
                  child: NeuButton(
                    primary: true,
                    onPressed: submitting ? null : _submit,
                    padding: const EdgeInsets.symmetric(vertical: AppTheme.s12),
                    child: Text(submitting ? 'Saving…' : 'Save policy'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A settings card whose long explanation sits behind an (i) button, so the
/// fields stay in view and the page stays short.
class _PolicySection extends StatefulWidget {
  final IconData icon;
  final String title;
  final String note;
  final Widget child;

  const _PolicySection({
    required this.icon,
    required this.title,
    required this.note,
    required this.child,
  });

  @override
  State<_PolicySection> createState() => _PolicySectionState();
}

class _PolicySectionState extends State<_PolicySection> {
  bool _showNote = false;

  @override
  Widget build(BuildContext context) {
    final icon = widget.icon;
    final title = widget.title;
    final note = widget.note;
    final child = widget.child;
    return NeuCard(
      radius: AppTheme.rLarge,
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppTheme.accent, Color(0xFF10499A)],
                  ),
                  borderRadius: BorderRadius.circular(AppTheme.rSmall),
                  boxShadow: const [
                    BoxShadow(color: Color(0x2A1457AD), offset: Offset(0, 2), blurRadius: 5),
                  ],
                ),
                child: Icon(icon, size: 14, color: Colors.white),
              ),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              if (note.isNotEmpty)
                InkResponse(
                  onTap: () => setState(() => _showNote = !_showNote),
                  radius: 18,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      _showNote ? Icons.info_rounded : Icons.info_outline_rounded,
                      size: 18,
                      color: _showNote ? AppTheme.accent : AppTheme.muted,
                    ),
                  ),
                ),
            ],
          ),
          if (_showNote) ...[
            const SizedBox(height: AppTheme.s8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppTheme.s8 + 2),
              decoration: BoxDecoration(
                color: AppTheme.accent.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(AppTheme.rSmall),
              ),
              child: Text(note, style: const TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.4)),
            ),
          ],
          const SizedBox(height: AppTheme.s12),
          child,
        ],
      ),
    );
  }
}

class _TimeField extends StatelessWidget {
  final String label;
  final TimeOfDay? time;
  final String hint;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final String placeholder;

  const _TimeField({
    required this.label,
    required this.time,
    required this.hint,
    required this.onTap,
    this.onClear,
    this.placeholder = '',
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTheme.fieldLabel(context)),
        const SizedBox(height: AppTheme.s8),
        GestureDetector(
          onTap: onTap,
          child: NeuPressed(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8 + 2),
            child: Row(
              children: [
                const Icon(Icons.access_time_rounded, size: 15, color: AppTheme.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    time?.format(context) ?? placeholder,
                    style: TextStyle(
                      color: time == null ? AppTheme.muted : AppTheme.heading,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (onClear != null)
                  GestureDetector(
                    onTap: onClear,
                    child: const Icon(Icons.close_rounded, size: 16, color: AppTheme.muted),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppTheme.s4),
        Text(hint, style: const TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.3)),
      ],
    );
  }
}
