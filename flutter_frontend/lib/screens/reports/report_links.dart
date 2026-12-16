// The way out of a report: every figure can open the page that holds its rows.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/me.dart';
import '../shell/feature.dart';

/// The dates a report was showing when a link was followed, so the page it
/// opens starts on the same ones. The shell clears it on every other move.
final reportRangeProvider = StateProvider<({String from, String to})?>((ref) => null);

/// The sections [me] may be sent to: only pages the sidebar would show them.
Set<String> openableSections(Me me) => {
  for (final f in kFeatures)
    if (f.availableTo(me)) f.key,
};

/// Hands the report widgets below it their links. Without it (or for a page the
/// login cannot reach) a figure is just a figure.
class ReportLinks extends InheritedWidget {
  final void Function(String key)? open;
  final Set<String> allowed;

  const ReportLinks({super.key, required this.open, required this.allowed, required super.child});

  /// What tapping a link to [key] does; null when there is no link to draw.
  static VoidCallback? to(BuildContext context, String? key) {
    final links = context.dependOnInheritedWidgetOfExactType<ReportLinks>();
    final open = links?.open;
    if (key == null || open == null || !links!.allowed.contains(key)) return null;
    return () => open(key);
  }

  /// The section's name alone, for the narrow space on a tile.
  static String name(String key) => title(key).split(' · ').last;

  /// The sidebar's own name for a section, with its group where that helps.
  static String title(String key) {
    for (final f in kFeatures) {
      if (f.key == key) return f.group == 'Accounting Ledgers' ? 'Accounting Ledgers · ${f.title}' : f.title;
    }
    return key;
  }

  @override
  bool updateShouldNotify(ReportLinks old) => old.allowed.length != allowed.length || (old.open == null) != (open == null);
}
