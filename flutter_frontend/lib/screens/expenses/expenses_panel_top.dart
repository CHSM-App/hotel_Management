import 'package:flutter/material.dart';

import '../../widgets/neu.dart';
import '../theme.dart';

/// What sits above an Expenses tab's table on a wide screen: what the tab is
/// for on the left, its add button (in place of the phone's FAB) on the right.
class ExpensesPanelTop extends StatelessWidget {
  final String hint;
  final String? addLabel;
  final VoidCallback? onAdd;

  const ExpensesPanelTop({super.key, required this.hint, this.addLabel, this.onAdd});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.s8, bottom: AppTheme.s12),
      child: Row(
        children: [
          Expanded(child: Text(hint, style: const TextStyle(color: AppTheme.muted, fontSize: 12.5, height: 1.4))),
          if (addLabel != null) ...[
            const SizedBox(width: AppTheme.s16),
            IntrinsicWidth(child: NeuButton(primary: true, onPressed: onAdd, child: Text(addLabel!))),
          ],
        ],
      ),
    );
  }
}
