import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../domain/models/booking_edit.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

const _kinds = {
  'EDIT': 'Edited',
  'CANCEL': 'Cancelled',
  'CHECK_IN': 'Checked in',
  'CHECK_OUT': 'Checked out',
  'OVERSTAY': 'Stay extended',
  'ADVANCE': 'Advance payment',
  'BILL': 'Bill issued',
  'BILL_VOID': 'Bill voided',
};

/// Who changed this booking after it was created. Owner only; fetched when
/// opened.
class BookingHistory extends ConsumerStatefulWidget {
  final int bookingId;

  const BookingHistory({super.key, required this.bookingId});

  @override
  ConsumerState<BookingHistory> createState() => _BookingHistoryState();
}

class _BookingHistoryState extends ConsumerState<BookingHistory> {
  Future<List<BookingEdit>>? _edits;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(color: AppTheme.muted, fontSize: 12);
    return NeuCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        title: const Text('Edit history', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        shape: const Border(),
        childrenPadding: const EdgeInsets.fromLTRB(AppTheme.s12, 0, AppTheme.s12, AppTheme.s12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        onExpansionChanged: (open) {
          if (open) {
            setState(() {
              _edits = ref.read(bookingUsecaseProvider).bookingEdits(widget.bookingId);
            });
          }
        },
        children: [
          FutureBuilder<List<BookingEdit>>(
            future: _edits,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text('Could not load the history.', style: muted);
              }
              final edits = snapshot.data;
              if (edits == null) return const Text('Loading…', style: muted);
              if (edits.isEmpty) {
                return const Text('No changes since this booking was made.', style: muted);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final e in edits) ...[
                    const Divider(),
                    Text(
                      '${_kinds[e.kind] ?? 'Edited'} by ${e.userName ?? 'Unknown user'}',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    Text(
                      [
                        if (e.at != null) DateFormat('d MMM yyyy, h:mm a').format(e.at!),
                        ?e.device,
                      ].join(' · '),
                      style: muted,
                    ),
                    for (final c in e.changes) Text(c, style: const TextStyle(fontSize: 12)),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
