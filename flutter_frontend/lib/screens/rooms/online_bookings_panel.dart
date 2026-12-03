import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/channel_manager.dart';
import '../../presentation/providers/channel_provider.dart';
import '../../widgets/neu.dart';
import '../../widgets/ota_widgets.dart';
import '../theme.dart';

/// Online bookings (Aiosell), the owner's side: pause or resume, how each
/// Aiosell room type maps to one of our categories, whether rooms and prices
/// are reaching the booking sites, and the online bookings that need the desk.
/// The same page as the web's ChannelManagerPanel.jsx, against the same
/// /channel endpoints. The hotel code is read-only: Vengurla Tech sets it.
class OnlineBookingsPanel extends ConsumerStatefulWidget {
  const OnlineBookingsPanel({super.key});

  @override
  ConsumerState<OnlineBookingsPanel> createState() => _OnlineBookingsPanelState();
}

class _OnlineBookingsPanelState extends ConsumerState<OnlineBookingsPanel> {
  List<ChannelRoomMap>? _rows; // the editable copy of the room map
  String? _error;
  String? _notice;
  String _busy = '';

  void _refresh() {
    ref.invalidate(channelStateProvider);
    ref.invalidate(channelAttentionCountProvider);
  }

  Future<void> _run(String name, Future<String?> Function() work) async {
    setState(() {
      _busy = name;
      _error = null;
      _notice = null;
    });
    try {
      final done = await work();
      if (mounted && done != null) setState(() => _notice = done);
    } catch (e) {
      if (mounted) setState(() => _error = apiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = '');
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(channelStateProvider);
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: apiErrorMessage(e),
        action: NeuButton(onPressed: _refresh, child: const Text('Try again')),
      ),
      data: _content,
    );
  }

  Widget _content(ChannelState data) {
    final conn = data.connection;
    _rows ??= [...data.maps];
    final pad = AppTheme.gutter(context);
    const gap = SizedBox(height: AppTheme.s12);

    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      color: AppTheme.accent,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(pad, AppTheme.s8, pad, AppTheme.s24),
        children: [
          const Text(
            'Bookings from Booking.com, Agoda, MakeMyTrip and other sites arrive here automatically, and your free '
            'rooms and prices are sent back to them.',
            style: TextStyle(color: AppTheme.muted, fontSize: 13),
          ),
          if (!data.configured) ...[
            const SizedBox(height: AppTheme.s8),
            const Text(
              'The booking connection is not set up on this server yet, so nothing is sent out. Incoming bookings still work once '
              'the booking service has your webhook address.',
              style: TextStyle(color: AppTheme.accentInk, fontSize: 13),
            ),
          ],
          gap,
          if ((conn?.errorCount ?? 0) > 0) ...[_failureBanner(conn!), gap],
          if (_error != null) ...[_banner(_error!, error: true), gap],
          if (_notice != null) ...[_banner(_notice!), gap],
          _card('Needs your attention', _attention(data)),
          gap,
          _card('Connection', _connection(data)),
          gap,
          _card('Room types', _roomTypes(data)),
          gap,
          _card('Keep booking sites up to date', _keepInStep(data)),
        ],
      ),
    );
  }

  Widget _banner(String text, {bool error = false}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(AppTheme.s12),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFDE8E6) : const Color(0xFFE3F4EA),
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
    ),
    child: Text(
      text,
      style: TextStyle(color: error ? const Color(0xFF8F1D14) : const Color(0xFF17683A), fontSize: 13),
    ),
  );

  Widget _failureBanner(ChannelConnection conn) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(AppTheme.s12),
    decoration: BoxDecoration(color: const Color(0xFFFDE8E6), borderRadius: BorderRadius.circular(AppTheme.rMedium)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Rooms and prices are not reaching the booking sites.',
          style: TextStyle(color: Color(0xFF8F1D14), fontWeight: FontWeight.w700, fontSize: 13),
        ),
        if ((conn.lastError ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(conn.lastError!, style: const TextStyle(color: Color(0xFF8F1D14), fontSize: 13)),
          ),
        const SizedBox(height: AppTheme.s8),
        NeuButton(
          primary: true,
          onPressed: _busy.isEmpty ? () => _run('push', _retryPush) : null,
          child: Text(_busy == 'push' ? 'Trying…' : 'Try again'),
        ),
      ],
    ),
  );

  Widget _card(String title, Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(AppTheme.s12),
    decoration: BoxDecoration(
      color: AppTheme.card,
      borderRadius: BorderRadius.circular(AppTheme.rMedium + 2),
      border: Border.all(color: AppTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppTheme.s8),
        child,
      ],
    ),
  );

  // ── Needs your attention ───────────────────────────────────────────────────

  Widget _attention(ChannelState data) {
    if (data.attention.isEmpty) {
      return const Text('Nothing. Every online booking has been placed.', style: TextStyle(color: AppTheme.muted));
    }
    return Column(
      children: [
        for (final e in data.attention)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: AppTheme.s8),
            padding: const EdgeInsets.all(AppTheme.s12),
            decoration: BoxDecoration(
              border: const Border(left: BorderSide(color: Color(0xFFC97A00), width: 3)),
              color: AppTheme.bg,
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${channelInfo(e.channel).name} · ${e.bookingId ?? ''}',
                  style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13),
                ),
                Text(
                  '${e.action ?? ''} · ${e.receivedAt ?? ''}',
                  style: const TextStyle(color: AppTheme.muted, fontSize: 11),
                ),
                const SizedBox(height: 4),
                Text(e.message ?? '', style: const TextStyle(color: AppTheme.text, fontSize: 13)),
                const SizedBox(height: AppTheme.s8),
                Wrap(
                  spacing: AppTheme.s8,
                  runSpacing: AppTheme.s8,
                  children: [
                    NeuButton(
                      primary: true,
                      onPressed: _busy.isEmpty ? () => _run('item-${e.id}', () => _retryItem(e.id)) : null,
                      child: Text(_busy == 'item-${e.id}' ? 'Trying…' : 'Try placing again'),
                    ),
                    NeuButton(
                      onPressed: _busy.isEmpty ? () => _run('item-${e.id}', () => _resolveItem(e.id)) : null,
                      child: const Text('I have handled it'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<String?> _retryItem(int id) async {
    final placed = await ref.read(apiServiceProvider).retryChannelEvent(id);
    return placed ? 'Placed. The booking is on the chart.' : 'Still could not place it. The reason is in the list.';
  }

  Future<String?> _resolveItem(int id) async {
    await ref.read(apiServiceProvider).resolveChannelEvent(id);
    return 'Marked as handled.';
  }

  // ── Connection ─────────────────────────────────────────────────────────────

  Widget _connection(ChannelState data) {
    final conn = data.connection;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('HOTEL CODE', style: TextStyle(color: AppTheme.muted, fontSize: 10, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(
          (conn?.hotelCode ?? '').isEmpty ? 'Not set yet' : conn!.hotelCode,
          style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700),
        ),
        Text(
          conn == null
              ? 'Vengurla Tech will set this once your property is registered for online bookings.'
              : 'Set by Vengurla Tech. Ask them if it is wrong.',
          style: const TextStyle(color: AppTheme.muted, fontSize: 12),
        ),
        const SizedBox(height: AppTheme.s8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Receive and send online bookings'),
          value: conn?.isEnabled ?? false,
          onChanged: conn == null || _busy.isNotEmpty
              ? null
              : (v) => _run('connection', () async {
                  await ref.read(apiServiceProvider).setChannelEnabled(v);
                  return 'Saved.';
                }),
        ),
        if ((conn?.lastSyncAt ?? '').isNotEmpty)
          Text('Last sync ${conn!.lastSyncAt}', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
      ],
    );
  }

  // ── Room types ─────────────────────────────────────────────────────────────

  Widget _roomTypes(ChannelState data) {
    final rows = _rows ?? const <ChannelRoomMap>[];
    final connected = data.connection != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Match each online room type to a category here. Rate plan codes are the ones the price is sent to '
          '(for example executive-d-ep, executive-d-cp).',
          style: TextStyle(color: AppTheme.muted, fontSize: 12),
        ),
        const SizedBox(height: AppTheme.s8),
        if (rows.isEmpty) const Text('No room types yet.', style: TextStyle(color: AppTheme.muted)),
        for (var i = 0; i < rows.length; i++)
          Container(
            margin: const EdgeInsets.only(bottom: AppTheme.s8),
            padding: const EdgeInsets.all(AppTheme.s8),
            decoration: BoxDecoration(
              color: AppTheme.bg,
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              children: [
                TextFormField(
                  key: ValueKey('code-$i-${rows[i].roomCode}'),
                  initialValue: rows[i].roomCode,
                  decoration: const InputDecoration(labelText: 'Online room code', isDense: true),
                  onChanged: (v) => rows[i] = rows[i].copyWith(roomCode: v),
                ),
                const SizedBox(height: AppTheme.s8),
                DropdownButtonFormField<int>(
                  key: ValueKey('cat-$i-${rows[i].categoryId}'),
                  initialValue: data.categories.any((c) => c.id == rows[i].categoryId) ? rows[i].categoryId : null,
                  decoration: const InputDecoration(labelText: 'Our category', isDense: true),
                  items: [for (final c in data.categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
                  onChanged: (v) => setState(() => rows[i] = rows[i].copyWith(categoryId: v)),
                ),
                const SizedBox(height: AppTheme.s8),
                TextFormField(
                  key: ValueKey('plans-$i-${rows[i].rateplanCodes}'),
                  initialValue: rows[i].rateplanCodes,
                  decoration: const InputDecoration(labelText: 'Rate plan codes', isDense: true),
                  onChanged: (v) => rows[i] = rows[i].copyWith(rateplanCodes: v),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => setState(() => rows.removeAt(i)),
                    child: const Text('Remove'),
                  ),
                ),
              ],
            ),
          ),
        Wrap(
          spacing: AppTheme.s8,
          runSpacing: AppTheme.s8,
          children: [
            NeuButton(
              onPressed: () => setState(() => rows.add(const ChannelRoomMap(roomCode: ''))),
              child: const Text('Add a row'),
            ),
            NeuButton(
              onPressed: connected && data.configured && _busy.isEmpty ? () => _run('fill', () => _fill(rows)) : null,
              child: Text(_busy == 'fill' ? 'Loading…' : 'Load room types'),
            ),
            NeuButton(
              primary: true,
              onPressed: connected && _busy.isEmpty ? () => _run('maps', () => _saveMaps(rows)) : null,
              child: Text(_busy == 'maps' ? 'Saving…' : 'Save room types'),
            ),
          ],
        ),
      ],
    );
  }

  Future<String?> _fill(List<ChannelRoomMap> current) async {
    final fromAiosell = await ref.read(apiServiceProvider).channelPropertyRooms();
    final merged = [
      for (final r in fromAiosell)
        current.firstWhere((c) => c.roomCode == r.roomCode, orElse: () => r),
    ];
    setState(() => _rows = merged);
    return 'Room types loaded. Choose a category for each, then save.';
  }

  Future<String?> _saveMaps(List<ChannelRoomMap> rows) async {
    final maps = [
      for (final r in rows)
        if (r.roomCode.trim().isNotEmpty && r.categoryId != null) r,
    ];
    await ref.read(apiServiceProvider).saveChannelRoomMaps(maps);
    setState(() => _rows = null); // re-read from the server
    return 'Room mapping saved.';
  }

  // ── Keep in step ───────────────────────────────────────────────────────────

  Widget _keepInStep(ChannelState data) {
    final ready = data.connection != null && data.configured && _busy.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Rooms and prices are sent within a minute of any change, and the system checks every few hours for '
          'bookings it may have missed. These buttons do it right now.',
          style: TextStyle(color: AppTheme.muted, fontSize: 12),
        ),
        const SizedBox(height: AppTheme.s8),
        Wrap(
          spacing: AppTheme.s8,
          runSpacing: AppTheme.s8,
          children: [
            NeuButton(
              onPressed: ready ? () => _run('reconcile', _checkMissed) : null,
              child: Text(_busy == 'reconcile' ? 'Checking…' : 'Check for missed bookings'),
            ),
            NeuButton(
              onPressed: ready ? () => _run('push', _retryPush) : null,
              child: Text(_busy == 'push' ? 'Sending…' : 'Send rooms and prices now'),
            ),
          ],
        ),
      ],
    );
  }

  Future<String?> _retryPush() async {
    await ref.read(apiServiceProvider).retryChannelPush();
    return 'Sent. If it failed again, the message above says why.';
  }

  Future<String?> _checkMissed() async {
    final c = await ref.read(apiServiceProvider).reconcileChannel();
    final added = (c['added'] as num?)?.toInt() ?? 0;
    final cancelled = (c['cancelled'] as num?)?.toInt() ?? 0;
    final checked = (c['checked'] as num?)?.toInt() ?? 0;
    if (added + cancelled > 0) {
      return 'Found $added missed ${added == 1 ? 'booking' : 'bookings'}'
          '${cancelled > 0 ? ' and $cancelled missed ${cancelled == 1 ? 'cancellation' : 'cancellations'}' : ''}, '
          'and applied them.';
    }
    return 'Checked $checked online ${checked == 1 ? 'reservation' : 'reservations'}. Nothing was missing.';
  }
}
