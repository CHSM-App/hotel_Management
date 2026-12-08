import 'package:flutter/material.dart';

import '../../widgets/format.dart';
import '../theme.dart';

/// One money figure on a [BillCard].
class BillFigure {
  final String label;
  final num? value;
  final Color color;
  final bool strike;

  const BillFigure(
    this.label,
    this.value, {
    this.color = AppTheme.heading,
    this.strike = false,
  });
}

/// The card every issued bill and advance receipt is listed as. It reads top to
/// bottom: who and how much, which document, then how it was paid.
class BillCard extends StatelessWidget {
  /// "Tax invoice 53" — the highlighted tag.
  final String number;
  final String? guest;
  final String subtitle;

  /// The first is the headline amount; the rest are its breakdown.
  final List<BillFigure> figures;

  final String status;
  final Color statusColor;

  /// Anything that needs its own line: a split tender, why it was voided.
  final String? note;

  final VoidCallback onView;
  final VoidCallback? onPrint;

  /// The "more" menu: label to action.
  final Map<String, VoidCallback> more;

  const BillCard({
    super.key,
    required this.number,
    required this.guest,
    required this.subtitle,
    required this.figures,
    required this.status,
    required this.statusColor,
    required this.onView,
    this.note,
    this.onPrint,
    this.more = const {},
  });

  @override
  Widget build(BuildContext context) {
    final head = figures.first;
    // On a small phone the guest's name gets a line of its own.
    final small = MediaQuery.sizeOf(context).width < 380;
    final name = Text(
      guest ?? '',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: AppTheme.heading,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onView,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s12,
              AppTheme.s12,
              AppTheme.s12,
              6,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      constraints: const BoxConstraints(maxWidth: 170),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.sidebarBrand,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        number,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(child: small ? const SizedBox.shrink() : name),
                    const SizedBox(width: AppTheme.s8),
                    Text(
                      formatPrice(head.value),
                      style: TextStyle(
                        color: head.color,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        decoration: head.strike
                            ? TextDecoration.lineThrough
                            : null,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                if (small && guest != null) ...[
                  const SizedBox(height: 6),
                  name,
                ],
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                ),
                if (figures.length > 1) ...[
                  const SizedBox(height: AppTheme.s8),
                  Wrap(
                    spacing: AppTheme.s16,
                    runSpacing: 4,
                    children: [
                      for (final f in figures.skip(1))
                        Text.rich(
                          TextSpan(
                            text: '${f.label}  ',
                            style: const TextStyle(
                              color: AppTheme.muted,
                              fontSize: 12.5,
                            ),
                            children: [
                              TextSpan(
                                text: formatPrice(f.value),
                                style: TextStyle(
                                  color: f.color,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
                if (note != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    note!,
                    style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                  ),
                ],
                const SizedBox(height: AppTheme.s8),
                const Divider(height: 1, color: AppTheme.border),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(Icons.circle, size: 8, color: statusColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    // The card itself opens the bill, so a small phone drops this.
                    if (!small)
                      TextButton(
                        onPressed: onView,
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.sidebarBrand,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('View'),
                      ),
                    if (onPrint != null)
                      IconButton(
                        onPressed: onPrint,
                        tooltip: 'Print',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.print_outlined,
                          size: 18,
                          color: AppTheme.sidebarBrand,
                        ),
                      ),
                    if (more.isNotEmpty)
                      PopupMenuButton<VoidCallback>(
                        tooltip: 'More',
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.more_vert_rounded,
                          size: 18,
                          color: AppTheme.sidebarBrand,
                        ),
                        onSelected: (run) => run(),
                        itemBuilder: (_) => [
                          for (final e in more.entries)
                            PopupMenuItem(value: e.value, child: Text(e.key)),
                        ],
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
}
