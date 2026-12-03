import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../domain/models/channel_manager.dart';
import 'view_model_provider.dart';

/// Online bookings (Aiosell): the owner's setup screen, refreshed with
/// `ref.invalidate` after anything is saved.
final channelStateProvider = FutureProvider.autoDispose<ChannelState>(
  (ref) => ref.watch(apiServiceProvider).channelState(),
);

/// The red number on the Rooms & Rates menu: online bookings the desk still has
/// to place, or sends to Aiosell that keep failing. Polled by the shell.
final channelAttentionCountProvider = FutureProvider.autoDispose<ChannelAttentionCount>(
  (ref) => ref.watch(apiServiceProvider).channelAttentionCount(),
);

/// What the sidebar shows on Rooms & Rates: zero unless Vengurla Tech switched
/// online bookings on for this property, so a hotel without it never asks.
final onlineBadgeProvider = Provider.autoDispose<int>((ref) {
  final enabled = ref.watch(authViewModelProvider.select((s) => s.me?.lodge.channelManager ?? false));
  if (!enabled) return 0;
  return ref.watch(channelAttentionCountProvider).maybeWhen(data: (d) => d.badge, orElse: () => 0);
});
