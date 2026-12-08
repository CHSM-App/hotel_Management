import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:checkin_karo/domain/models/menu.dart';
import 'package:checkin_karo/domain/usecase/food_setup_usecase.dart';
import 'package:checkin_karo/presentation/providers/view_model_provider.dart';
import 'package:checkin_karo/presentation/view_models/menu_viewmodel.dart';
import 'package:checkin_karo/screens/food/menu_panel.dart';
import 'package:checkin_karo/screens/food/menu_item_form_page.dart';

class _NoUsecase implements FoodSetupUsecase {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _FakeMenu extends MenuViewModel {
  _FakeMenu() : super(_NoUsecase()) {
    state = const MenuState(
      sections: [
        MenuSection(
          id: 1,
          name: 'Main Course – Indian',
          items: [
            MenuItem(
              id: 1,
              name: 'Paneer Butter Masala Special Family Pack',
              description: 'Rich tomato gravy with cream',
              trackStock: true,
              portions: [
                MenuPortion(id: 1, label: 'Quarter', price: 120),
                MenuPortion(id: 2, label: 'Half', price: 180),
                MenuPortion(id: 3, label: 'Full', price: 320),
              ],
            ),
            MenuItem(
              id: 2,
              name: 'Chicken Handi',
              price: 360,
              foodType: 'NON_VEG',
              isAvailable: false,
            ),
          ],
        ),
        MenuSection(
          id: 2,
          name: 'Beverages',
          isActive: false,
          items: [MenuItem(id: 3, name: 'Lime Soda', price: 40)],
        ),
      ],
    );
  }

  @override
  Future<void> load() async {}
}

void main() {
  for (final width in [320.0, 600.0, 900.0, 1400.0]) {
    testWidgets('menu lays out and searches all sections at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [menuViewModelProvider.overrideWith((ref) => _FakeMenu())],
          child: const MaterialApp(home: Scaffold(body: MenuPanel())),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Chicken Handi'), findsOneWidget);
      expect(find.text('Lime Soda'), findsNothing);

      await tester.enterText(find.byType(TextField), 'soda');
      await tester.pump();
      expect(find.text('Lime Soda'), findsOneWidget);
      expect(find.text('Chicken Handi'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 900.0, 1400.0]) {
    testWidgets('dish form lays out with buttons under pricing at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 700);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [menuViewModelProvider.overrideWith((ref) => _FakeMenu())],
          child: const MaterialApp(home: MenuItemFormPage(defaultCategoryId: 1)),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Add a size').first, warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Type').hitTestable(), findsOneWidget);
      // The buttons scroll with the form, under the pricing fields.
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Add dish').hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Cancel')).dy,
        greaterThan(tester.getTopLeft(find.text('Track stock')).dy),
      );
    });
  }
}
