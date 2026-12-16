import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/domain/models/asset.dart' show Vendor;
import 'package:checkin_karo/domain/models/expense.dart';
import 'package:checkin_karo/domain/usecase/expenses_usecase.dart';
import 'package:checkin_karo/presentation/providers/view_model_provider.dart';
import 'package:checkin_karo/presentation/view_models/expenses_viewmodel.dart';
import 'package:checkin_karo/screens/expenses/expenses_categories_panel.dart';
import 'package:checkin_karo/screens/expenses/expenses_recurring_panel.dart';
import 'package:checkin_karo/screens/expenses/expenses_vendors_panel.dart';
import 'package:checkin_karo/widgets/desk_table.dart';

class _Usecase implements ExpensesUsecase {
  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #categories => Future.value([const ExpenseCategory(id: 1, name: 'Utilities')]),
    #vendors => Future.value([const Vendor(id: 1, name: 'A very long vendor name that must not overflow', phone: '9999999999')]),
    #templates => Future.value([const RecurringTemplate(id: 1, title: 'Rent', categoryName: 'Rent', nextDueDate: '2026-01-01')]),
    _ => super.noSuchMethod(i),
  };
}

void main() {
  const panels = [ExpensesRecurringPanel(), ExpensesVendorsPanel(), ExpensesCategoriesPanel()];
  for (final width in [360.0, 800.0, 1500.0]) {
    testWidgets('expense tabs lay out at $width wide', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final panel in panels) {
        final vm = ExpensesViewModel(_Usecase());
        await vm.loadCatalogue();
        await tester.pumpWidget(ProviderScope(
          key: UniqueKey(),
          overrides: [expensesViewModelProvider.overrideWith((ref) => vm)],
          child: MaterialApp(home: Scaffold(body: panel)),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(DeskTablePage), width < 600 ? findsNothing : findsOneWidget);
      }
    });
  }
}
