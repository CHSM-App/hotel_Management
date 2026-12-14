import 'package:flutter/material.dart';

import '../../domain/models/draft.dart';
import '../../domain/models/ota_channel.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

const _mealPlans = ['EP', 'CP', 'MAP', 'AP'];

/// "Booked through" on the booking form: a direct booking, or a platform one
/// with what its voucher says. Writes into [ota] and calls [onChanged].
class OtaBookingCard extends StatefulWidget {
  final OtaDraft ota;

  /// No "Direct" choice: the form was opened for a platform booking.
  final bool platformRequired;
  final bool editing;
  final String? error;
  final VoidCallback onChanged;

  const OtaBookingCard({
    super.key,
    required this.ota,
    required this.platformRequired,
    required this.onChanged,
    this.editing = false,
    this.error,
  });

  @override
  State<OtaBookingCard> createState() => _OtaBookingCardState();
}

class _OtaBookingCardState extends State<OtaBookingCard> {
  late final _other = TextEditingController(text: widget.ota.otherName);
  late final _bookingId = TextEditingController(text: widget.ota.bookingId);
  late final _amount = TextEditingController(text: widget.ota.amount);
  late final _commission = TextEditingController(text: widget.ota.commission);

  @override
  void dispose() {
    _other.dispose();
    _bookingId.dispose();
    _amount.dispose();
    _commission.dispose();
    super.dispose();
  }

  void _set(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  Widget _field(TextEditingController controller, String label, ValueChanged<String> save, {bool required = false, bool money = false}) =>
      NeuField(
        controller: controller,
        label: label,
        required: required,
        dense: true,
        keyboardType: money ? const TextInputType.numberWithOptions(decimal: true) : null,
        onChanged: (v) => _set(() => save(v)),
      );

  @override
  Widget build(BuildContext context) {
    final ota = widget.ota;
    final showFields = widget.platformRequired || ota.platform != null;

    return NeuCard(
      shadow: AppTheme.subtle,
      padding: const EdgeInsets.all(AppTheme.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Label and a box of its own width: a full-width dropdown left one
          // short word stranded across a wide screen.
          Row(
            children: [
              const SizedBox(width: AppTheme.s4),
              const Icon(Icons.storefront_outlined, size: 18, color: AppTheme.accent),
              const SizedBox(width: AppTheme.s8),
              Text(
                'Booked through',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppTheme.heading,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: AppTheme.s12),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: SizedBox(
                    height: 40,
                    child: NeuPressed(
                      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          value: ota.platform,
                          isExpanded: true,
                          isDense: true,
                          borderRadius: BorderRadius.circular(AppTheme.rMedium),
                          dropdownColor: AppTheme.card,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.muted),
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: AppTheme.heading,
                            fontWeight: FontWeight.w600,
                          ),
                          hint: const Text('Choose the platform', overflow: TextOverflow.ellipsis),
                          items: [
                            if (!widget.platformRequired) const DropdownMenuItem(value: null, child: Text('Direct')),
                            for (final key in kOtaPlatforms) DropdownMenuItem(value: key, child: Text(channelInfo(key).name)),
                            const DropdownMenuItem(value: 'other', child: Text('Other platform')),
                          ],
                          onChanged: (v) => _set(() => ota.platform = v),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (showFields) ...[
            const SizedBox(height: AppTheme.s8),
            if (ota.platform == 'other') ...[
              _field(_other, 'Platform name', (v) => ota.otherName = v, required: true),
              const SizedBox(height: AppTheme.s8),
            ],
            _field(_bookingId, 'Platform booking ID', (v) => ota.bookingId = v, required: true),
            const SizedBox(height: AppTheme.s8),
            _field(_amount, 'Amount the guest pays, GST included', (v) => ota.amount = v, required: true, money: true),
            const SizedBox(height: AppTheme.s8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Paid online')),
                ButtonSegment(value: true, label: Text('Pay at hotel')),
              ],
              selected: {ota.payAtHotel},
              showSelectedIcon: false,
              onSelectionChanged: (v) => _set(() => ota.payAtHotel = v.first),
            ),
            const SizedBox(height: AppTheme.s8),
            _field(_commission, 'Platform commission (optional)', (v) => ota.commission = v, money: true),
            const SizedBox(height: AppTheme.s8),
            DropdownButtonFormField<String?>(
              initialValue: ota.mealPlan,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Meals (optional)', isDense: true),
              items: [
                const DropdownMenuItem(value: null, child: Text('Not stated')),
                for (final plan in _mealPlans) DropdownMenuItem(value: plan, child: Text(mealPlanLabel(plan)!)),
              ],
              onChanged: (v) => _set(() => ota.mealPlan = v),
            ),
          ],
          if (widget.editing) ...[
            const SizedBox(height: AppTheme.s4),
            const Text(
              'Changing the dates keeps each night’s price; change the amount to set a new total.',
              style: TextStyle(color: AppTheme.text, fontSize: 12),
            ),
          ],
          if (widget.error != null) ...[
            const SizedBox(height: AppTheme.s4),
            Text(widget.error!, style: const TextStyle(color: AppTheme.danger, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

/// What stands in for the rate quote on a platform booking.
class OtaSummary extends StatelessWidget {
  final OtaDraft ota;

  /// Money taken at the desk now (pay-at-hotel stays only).
  final num advance;

  const OtaSummary({super.key, required this.ota, required this.advance});

  @override
  Widget build(BuildContext context) {
    final total = ota.value;
    Widget row(String label, num amount, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: AppTheme.text, fontWeight: strong ? FontWeight.w700 : null))),
          Text(formatPrice(amount), style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700)),
        ],
      ),
    );
    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Column(
        children: [
          row('Platform amount', total, strong: true),
          if (ota.payAtHotel) ...[
            row('Advance taken', advance),
            row('Balance due at hotel', total > advance ? total - advance : 0, strong: true),
          ] else ...[
            row('Paid online to the platform', total),
            row('Balance due at hotel', 0, strong: true),
          ],
        ],
      ),
    );
  }
}
