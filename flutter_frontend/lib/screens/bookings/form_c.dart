import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/booking.dart';
import '../../widgets/adaptive_grid.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

/// Form C — particulars of foreign guests, reported to FRRO within 24 hours of
/// check-in. Mirrors FormC.jsx: the same fields, groups and endpoint.
///
/// A guest's particulars are a plain map in the API's own field names.
typedef FormCData = Map<String, dynamic>;

// (field, label), grouped the way the portal's Form C reads. Fields ending in
// Date / Expiry / OfBirth are picked from a calendar.
const _groups = [
  (
    'Identity',
    [
      ('nationality', 'Nationality *'),
      ('gender', 'Gender'),
      ('dateOfBirth', 'Date of birth'),
      ('homeAddress', 'Permanent address (home country)'),
    ],
  ),
  (
    'Passport',
    [
      ('passportNo', 'Passport no. *'),
      ('passportIssuePlace', 'Issued at'),
      ('passportIssueDate', 'Issue date'),
      ('passportExpiry', 'Expiry date'),
    ],
  ),
  (
    'Visa',
    [
      ('visaNo', 'Visa no.'),
      ('visaType', 'Visa type'),
      ('visaIssuePlace', 'Issued at'),
      ('visaIssueDate', 'Issue date'),
      ('visaExpiry', 'Expiry date'),
    ],
  ),
  (
    'Arrival in India',
    [
      ('arrivalDateIndia', 'Date of arrival'),
      ('arrivalPort', 'Port of arrival'),
      ('arrivedFrom', 'Arrived from'),
      ('nextDestination', 'Next destination'),
      ('purposeOfVisit', 'Purpose of visit'),
    ],
  ),
];

bool _isDate(String field) =>
    field.endsWith('Date') ||
    field.endsWith('Expiry') ||
    field.endsWith('OfBirth') ||
    field == 'arrivalDateIndia';

/// What the server would refuse, said before sending.
String? formCError(Iterable<FormCData> guests) {
  bool blank(Object? v) => v == null || '$v'.trim().isEmpty;
  return guests.any((g) => blank(g['nationality']) || blank(g['passportNo']))
      ? 'Form C needs a nationality and passport number for each foreign guest.'
      : null;
}

/// Only what the endpoint takes, with blanks left out.
FormCData formCPayload(FormCData data, int? bookingGuestId) => {
  for (final (_, fields) in _groups)
    for (final (field, _) in fields)
      if (data[field] != null && '${data[field]}'.trim().isNotEmpty)
        field: _isDate(field)
            ? '${data[field]}'.split('T').first
            : '${data[field]}'.trim(),
  'bookingGuestId': bookingGuestId,
};

/// One guest's "foreign national" tick and, once ticked, their fields.
/// [value] is edited in place; null means not ticked.
class ForeignGuestCard extends StatelessWidget {
  final String name;
  final FormCData? value;
  final String? hint;
  final ValueChanged<bool> onToggle;

  const ForeignGuestCard({
    super.key,
    required this.name,
    required this.value,
    required this.onToggle,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final data = value;
    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.s8),
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s12,
        vertical: AppTheme.s4,
      ),
      decoration: BoxDecoration(
        border: Border.all(color: AppTheme.border2),
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
      ),
      // The tick's ink needs a Material above the card's white fill.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              value: data != null,
              onChanged: (v) => onToggle(v ?? false),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                '$name is a foreign national',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: data == null && hint != null
                  ? Text(hint!, style: const TextStyle(fontSize: 12))
                  : null,
            ),
            if (data != null)
              for (final (title, fields) in _groups) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s4),
                  child: Text(
                    title.toUpperCase(),
                    style: const TextStyle(
                      color: AppTheme.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                AdaptiveGrid(
                  minTileWidth: 200,
                  children: [
                    for (final (field, label) in fields)
                      // Keyed by the map, so another guest's values rebuild it.
                      // A string, not a record: `ObjectKey((data, field))` is a
                      // new object every build, so every rebuild (the keyboard
                      // opening resizes the screen) recreated the field and
                      // dropped its focus — the keyboard shut as it opened.
                      _Field(
                        key: ValueKey('${identityHashCode(data)}-$field'),
                        data: data,
                        field: field,
                        label: label,
                      ),
                  ],
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _Field extends StatefulWidget {
  final FormCData data;
  final String field;
  final String label;
  const _Field({
    super.key,
    required this.data,
    required this.field,
    required this.label,
  });

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  late final _controller = TextEditingController(text: _shown());

  String _shown() {
    final v = widget.data[widget.field]?.toString() ?? '';
    return v.isNotEmpty && _isDate(widget.field) ? formatIsoDate(v) : v;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showAppDatePicker(
      context: context,
      initialDate:
          DateTime.tryParse(widget.data[widget.field]?.toString() ?? '') ?? now,
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year + 30),
    );
    if (picked == null || !mounted) return;
    widget.data[widget.field] = picked.toIso8601String().split('T').first;
    _controller.text = _shown();
  }

  @override
  Widget build(BuildContext context) {
    final date = _isDate(widget.field);
    return NeuField(
      controller: _controller,
      label: widget.label,
      hint: date
          ? 'Pick a date'
          : (widget.field == 'gender' ? 'Male / Female / Other' : null),
      maxLength: widget.field == 'gender' ? 10 : null,
      readOnly: date,
      onTap: date ? _pickDate : null,
      forceUppercase: widget.field == 'passportNo',
      onChanged: (v) => widget.data[widget.field] = v,
    );
  }
}

/// The saved stay's Form C window.
Future<void> showFormCDialog(BuildContext context, Booking booking) =>
    showAppDialog<void>(
      context,
      width: 720,
      builder: (_) => _FormCDialog(booking: booking),
    );

class _FormCDialog extends ConsumerStatefulWidget {
  final Booking booking;
  const _FormCDialog({required this.booking});

  @override
  ConsumerState<_FormCDialog> createState() => _FormCDialogState();
}

class _FormCDialogState extends ConsumerState<_FormCDialog> {
  /// Ticked guests, by booking guest id; null is the primary guest.
  Map<int?, FormCData>? _data;
  String? _error;
  String? _notice;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(() => ref.read(apiServiceProvider).formC(widget.booking.id));
  }

  Future<void> _run(
    Future<List<FormCData>> Function() call, {
    String? done,
  }) async {
    setState(() {
      _busy = true;
      _error = _notice = null;
    });
    try {
      final rows = await call();
      if (!mounted) return;
      setState(() {
        _data = {
          for (final r in rows) (r['bookingGuestId'] as num?)?.toInt(): {...r},
        };
        _notice = done;
      });
    } catch (e) {
      if (mounted) setState(() => _error = apiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final data = _data!;
    final problem = formCError(data.values);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    _run(
      () => ref.read(apiServiceProvider).saveFormC(widget.booking.id, [
        for (final e in data.entries) formCPayload(e.value, e.key),
      ]),
      done: 'Saved.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final people = <(int?, String)>[
      (null, widget.booking.guestName ?? 'Primary guest'),
      for (final g in widget.booking.guests) (g.id, g.name),
    ];
    return Padding(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Form C', style: Theme.of(context).textTheme.titleMedium),
          const Text(
            'Report foreign guests to FRRO within 24 hours of check-in.',
            style: TextStyle(color: AppTheme.muted, fontSize: 12),
          ),
          const SizedBox(height: AppTheme.s12),
          if (data == null && _busy)
            const Center(child: CircularProgressIndicator()),
          if (data != null)
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final (id, name) in people)
                      ForeignGuestCard(
                        key: ValueKey(id),
                        name: name,
                        value: data[id],
                        onToggle: (on) => setState(
                          () => on ? data[id] = {} : data.remove(id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (_error != null)
            Text(
              _error!,
              style: const TextStyle(color: AppTheme.danger, fontSize: 13),
            ),
          if (_notice != null)
            Text(
              _notice!,
              style: const TextStyle(color: AppTheme.vacant, fontSize: 13),
            ),
          const SizedBox(height: AppTheme.s8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
              const SizedBox(width: AppTheme.s8),
              FilledButton(
                onPressed: _busy || data == null ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
