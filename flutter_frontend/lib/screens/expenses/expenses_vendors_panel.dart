import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/asset.dart' show Vendor;
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/desk_table.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'expenses_panel_top.dart';
import 'vendor_form_screen.dart';

/// Expenses > Vendors — mirrors the Vendors tab in ExpensesPanel.jsx: a
/// plain list, tap to edit. Same shared dbo.vendors directory Asset
/// inventory's own Setup tab edits — a vendor added here shows up there too.
class ExpensesVendorsPanel extends ConsumerWidget {
  const ExpensesVendorsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(expensesViewModelProvider);
    final vendors = state.vendors;

    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    final head = ExpensesPanelTop(
      hint: 'Anyone you regularly pay for supplies or services.',
      addLabel: 'Add vendor',
      onAdd: () => showVendorFormScreen(context),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          onRefresh: () => ref.read(expensesViewModelProvider.notifier).loadCatalogue(),
          color: AppTheme.accent,
          child: !phone && vendors.isNotEmpty
              ? DeskTablePage(
                  padding: EdgeInsets.symmetric(horizontal: g),
                  top: [head],
                  table: _table(context, ref, vendors),
                )
              : ListView(
                  padding: phone
                      ? const EdgeInsets.fromLTRB(AppTheme.s12, AppTheme.s4, AppTheme.s12, 88)
                      : EdgeInsets.fromLTRB(g, 0, g, AppTheme.s32),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (!phone) head,
                    if (state.catalogueLoading && vendors.isEmpty)
                      const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
                    else if (vendors.isEmpty)
                      const NeuNotice(icon: Icons.storefront_outlined, message: 'No vendors yet. Add anyone you regularly pay for supplies or services.')
                    else
                      for (final v in vendors)
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppTheme.s8),
                          child: _VendorCard(
                            vendor: v,
                            onTap: () => showVendorFormScreen(context, vendor: v),
                            onDelete: () => deleteVendorFlow(context, ref, v),
                          ),
                        ),
                  ],
                ),
        ),
        if (phone)
          Positioned(
            right: AppTheme.s16,
            bottom: AppTheme.s16,
            child: FloatingActionButton(
              backgroundColor: AppTheme.ctaBg(context),
              foregroundColor: AppTheme.ctaFg(context),
              onPressed: () => showVendorFormScreen(context),
              child: const Icon(Icons.add_rounded),
            ),
          ),
      ],
    );
  }

  DeskTable _table(BuildContext context, WidgetRef ref, List<Vendor> vendors) => DeskTable(
    minScale: 0.85,
    actionsWidth: 100,
    columns: const [
      DeskColumn('Name', 180),
      DeskColumn('Specialty', 150),
      DeskColumn('Contact person', 140),
      DeskColumn('Phone', 120),
      DeskColumn('Email', 180, lowPriority: true),
      DeskColumn('Status', 80),
    ],
    rows: [
      for (final v in vendors)
        DeskRow(
          onTap: () => showVendorFormScreen(context, vendor: v),
          cells: [
            DeskText(v.name, bold: true),
            DeskText(v.specialty),
            DeskText(v.contactPerson),
            DeskText(v.phone, numeric: true),
            DeskText(v.email),
            DeskText(v.isActive ? 'Active' : 'Inactive', color: v.isActive ? null : AppTheme.muted),
          ],
          actions: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Edit vendor',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 18, color: AppTheme.muted),
                onPressed: () => showVendorFormScreen(context, vendor: v),
              ),
              IconButton(
                tooltip: 'Delete vendor',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.delete_outline, size: 18, color: AppTheme.danger),
                onPressed: () => deleteVendorFlow(context, ref, v),
              ),
            ],
          ),
        ),
    ],
  );
}

class _VendorCard extends StatelessWidget {
  final Vendor vendor;
  final VoidCallback onTap;

  final VoidCallback onDelete;

  const _VendorCard({required this.vendor, required this.onTap, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(vendor.name, style: Theme.of(context).textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  [
                    vendor.specialty.isEmpty ? 'No specialty set' : vendor.specialty,
                    if (vendor.phone.isNotEmpty) vendor.phone,
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppTheme.s8),
          const Icon(Icons.edit_outlined, size: 17, color: AppTheme.muted),
          IconButton(
            tooltip: 'Delete vendor',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline, size: 18, color: AppTheme.danger),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}
