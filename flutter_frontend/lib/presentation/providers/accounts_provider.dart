import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../domain/models/accounts.dart';

/// A ledger for one set of filters. Read-only, so it is a plain provider
/// rather than a view model: change a filter and a new query is fetched,
/// `ref.invalidate` re-reads after a voucher is saved.
final accountsLedgerProvider = FutureProvider.autoDispose.family<LedgerResponse, LedgerQuery>(
  (ref, query) => ref.watch(apiServiceProvider).accountsLedger(query.kind, query.toParams()),
);
