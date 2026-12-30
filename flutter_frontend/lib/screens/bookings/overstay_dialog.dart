import 'package:flutter/material.dart';

import '../../domain/models/overstay.dart';
import '../../widgets/format.dart';
import '../theme.dart';

/// What the desk answered: the day the guest left, whether the extra nights are
/// charged, and the departure to record (null = stamped when the bill settles).
typedef OverstayAnswer = ({String leftOn, bool addNights, String? leftAt});

/// Shown at checkout when the guest has stayed past the booked nights. Pops an
/// [OverstayAnswer], or nothing when closed. Open with barrierDismissible false.
class OverstayDialog extends StatefulWidget {
  const OverstayDialog({super.key, required this.late, required this.booked, required this.today});

  final Overstay late;

  /// The booked check-out date and today, at the property.
  final DateTime booked, today;

  @override
  State<OverstayDialog> createState() => _OverstayDialogState();
}

class _OverstayDialogState extends State<OverstayDialog> {
  late DateTime _leftOn = widget.today;

  /// Null until picked: the property's check-out time for an earlier day, now for today.
  TimeOfDay? _picked;
  bool _addNights = true;

  bool get _earlier => _leftOn.isBefore(widget.today);

  TimeOfDay get _time {
    if (_picked != null) return _picked!;
    if (_earlier) {
      final p = (widget.late.checkOutTime ?? '11:00').split(':');
      return TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1]));
    }
    // The property's clock (IST), whatever zone the device is set to.
    return TimeOfDay.fromDateTime(DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)));
  }

  String get _isoDay => _leftOn.toIso8601String().substring(0, 10);

  String get _leftAt {
    String two(int v) => '$v'.padLeft(2, '0');
    return '${_isoDay}T${two(_time.hour)}:${two(_time.minute)}:00+05:30';
  }

  Future<void> _pickDate() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _leftOn,
      firstDate: widget.booked,
      lastDate: widget.today,
    );
    if (day != null && mounted) {
      setState(() {
        _leftOn = day;
        _picked = null;
      });
    }
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(context: context, initialTime: _time);
    if (time != null && mounted) setState(() => _picked = time);
  }

  @override
  Widget build(BuildContext context) {
    final late = widget.late;
    String nights(int k) => '$k night${k == 1 ? '' : 's'}';
    final extra = (_leftOn.difference(widget.booked).inHours / 24).round();
    final adding = extra > 0 && _addNights;
    final future = DateTime.parse(_leftAt).isAfter(DateTime.now());
    const small = TextStyle(fontSize: 13, color: AppTheme.muted);

    // Only × and Back close it: not a tap outside, Escape or the back key.
    return PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: Text(
                        'Guest did not check out on time',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppTheme.heading),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                Text(
                  'Room ${late.roomNumber ?? ''} · booked for ${nights(late.plannedNights)} · checkout was ${formatIsoDate(late.checkOutDate)}',
                  style: small,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _field('Checkout date', formatIsoDate(_isoDay), Icons.calendar_today, _pickDate),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: _field('Checkout time', _time.format(context), Icons.schedule, _pickTime)),
                  ],
                ),
                if (future)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'This time is still to come. Enter an earlier time.',
                      style: TextStyle(fontSize: 13, color: Colors.red),
                    ),
                  ),
                const SizedBox(height: 16),
                if (extra > 0) ...[
                  const Text('How many nights to charge?', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _choice(
                    selected: _addNights,
                    title: 'Charge $extra extra night${extra == 1 ? '' : 's'}',
                    note: 'Total ${nights(late.plannedNights + extra)}, up to ${formatIsoDate(_isoDay)}',
                    price: '+${formatPrice(extra * late.lastNightRate)}',
                    priceNote: 'about $extra × ${formatPrice(late.lastNightRate)}',
                    onTap: () => setState(() => _addNights = true),
                  ),
                  const SizedBox(height: 8),
                  _choice(
                    selected: !_addNights,
                    title: 'Charge booked nights only',
                    note: '${nights(late.plannedNights)}, no extra charge',
                    price: formatPrice(0),
                    onTap: () => setState(() => _addNights = false),
                  ),
                ] else
                  Text('Checkout is on the booked date. The bill is for ${nights(late.plannedNights)}.'),
                if (adding && late.conflictGuest != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'This room is booked for another guest from ${formatIsoDate(late.conflictFrom)} (${late.conflictGuest}). Move that booking first to charge these nights.',
                      style: const TextStyle(fontSize: 13, color: Colors.red),
                    ),
                  ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.cta,
                        foregroundColor: AppTheme.ctaInk,
                        minimumSize: const Size(120, 48),
                      ),
                      onPressed: future
                          ? null
                          : () => Navigator.pop<OverstayAnswer>(context, (
                              leftOn: _isoDay,
                              addNights: adding,
                              // Today with no time picked means "left just now".
                              leftAt: _picked != null || _earlier ? _leftAt : null,
                            )),
                      child: const Text('Make bill'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(String label, String value, IconData icon, VoidCallback onTap) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      ),
      child: Row(
        children: [
          Expanded(child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Icon(icon, size: 16, color: AppTheme.muted),
        ],
      ),
    ),
  );

  Widget _choice({
    required bool selected,
    required String title,
    required String note,
    required String price,
    String? priceNote,
    required VoidCallback onTap,
  }) {
    const small = TextStyle(fontSize: 12, color: AppTheme.muted);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: selected ? AppTheme.sidebarBrandWash : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? AppTheme.navbar : AppTheme.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(
                  selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 20,
                  color: selected ? AppTheme.navbar : AppTheme.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w600, color: AppTheme.heading)),
                      Text(note, style: small),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(price, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.heading)),
                    if (priceNote != null) Text(priceNote, style: small),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
