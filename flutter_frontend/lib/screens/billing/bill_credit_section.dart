import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/billing_viewmodel.dart';
import '../../widgets/credit_section.dart';
import '../theme.dart';
import 'bill_ui.dart';

/// "Put on credit" for whichever bill is open on the billing screens (stay,
/// restaurant, event, service). Reads the draft off [BillingState] and tells the
/// view model when it changes so the payment rows' target follows.
///
/// Nothing when no bill is open or nothing is due — there is nothing to defer.
class BillCreditSection extends ConsumerWidget {
  final BillingState state;

  const BillCreditSection({super.key, required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = state.credit;
    if (draft == null || state.nothingDue) return const SizedBox.shrink();
    // Whoever this bill is for, so "+ New customer" opens already filled in.
    final stay = state.target;
    final event = state.eventTarget;
    final tab = state.foodTarget;
    final name = stay?.guestName ?? event?.organiserName ?? tab?.customerName ?? tab?.guestName;
    final phone = stay?.guestPhone ?? event?.organiserPhone ?? tab?.customerPhone ?? tab?.guestPhone;
    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.s8),
      child: BillPanel(
        child: CreditSection(
          // A new bill gets a fresh draft; the key makes the section's own
          // text controllers start over with it.
          key: ObjectKey(draft),
          draft: draft,
          showDivider: false,
          due: state.balanceDue,
          prefillName: name,
          prefillPhone: phone,
          onChanged: ref.read(billingViewModelProvider.notifier).creditChanged,
        ),
      ),
    );
  }
}
