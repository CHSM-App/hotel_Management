import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/invoice.dart';
import '../../domain/models/lodge_service.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../billing/issue_service_bill_screen.dart';
import '../theme.dart';

// The two things the desk does with a completed service, shared by Other
// services > Service use and Laundry > Guest laundry. The caller reloads its
// own list once these return.

/// Opens the bill for [usages] on their own document.
Future<void> openServiceBillScreen(BuildContext context, WidgetRef ref, List<ServiceUsage> usages) async {
  await ref.read(billingViewModelProvider.notifier).openServiceBill(usages);
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IssueServiceBillScreen()));
}

/// "Add to room bill": a use already tied to a stay goes straight on it;
/// otherwise the desk picks one of the guests staying in-house — mirrors
/// `openServicePick`/`addServicesToRoom` in Billing.jsx.
Future<void> addServicesToRoomBill(BuildContext context, WidgetRef ref, List<ServiceUsage> usages) async {
  final usageIds = usages.map((u) => u.id).toList();
  final bookingId = usages.first.bookingId;
  if (bookingId != null && usages.every((u) => u.bookingId == bookingId)) {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await ref.read(billingViewModelProvider.notifier).addServicesToRoom(usageIds, bookingId);
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text(ref.read(billingViewModelProvider).error ?? 'Could not add to the room bill.')),
      );
    }
    return;
  }
  await showDialog<bool>(context: context, builder: (_) => _AddServicesToRoomDialog(usageIds: usageIds));
}

class _AddServicesToRoomDialog extends ConsumerStatefulWidget {
  final List<int> usageIds;

  const _AddServicesToRoomDialog({required this.usageIds});

  @override
  ConsumerState<_AddServicesToRoomDialog> createState() => _AddServicesToRoomDialogState();
}

class _AddServicesToRoomDialogState extends ConsumerState<_AddServicesToRoomDialog> {
  List<InHouseGuest>? _guests;
  int? _bookingId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref
        .read(billingUsecaseProvider)
        .inHouseGuests()
        .then((guests) {
          if (!mounted) return;
          setState(() => _guests = guests);
        })
        .catchError((_) {
          if (!mounted) return;
          setState(() {
            _guests = const [];
            _error = 'Could not load guests.';
          });
        });
  }

  Future<void> _confirm() async {
    if (_bookingId == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref.read(billingViewModelProvider.notifier).addServicesToRoom(widget.usageIds, _bookingId!);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = ref.read(billingViewModelProvider).error ?? 'Could not add to the room bill.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.bg,
      title: const Text('Add the selected services to a guest\'s room bill', style: TextStyle(color: AppTheme.heading)),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              const SizedBox(height: AppTheme.s8),
            ],
            if (_guests == null)
              const Text('Loading guests…', style: TextStyle(color: AppTheme.muted))
            else if (_guests!.isEmpty)
              const Text('Nobody is checked in right now.', style: TextStyle(color: AppTheme.muted))
            else
              DropdownButtonFormField<int>(
                initialValue: _bookingId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Guest'),
                items: [
                  for (final g in _guests!)
                    DropdownMenuItem(
                      value: g.bookingId,
                      child: Text('Room ${g.roomNumber ?? ''} · ${g.guestName ?? ''}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _busy ? null : (v) => setState(() => _bookingId = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy || _bookingId == null ? null : _confirm,
          child: Text(_busy ? 'Adding…' : 'Add to room bill'),
        ),
      ],
    );
  }
}
