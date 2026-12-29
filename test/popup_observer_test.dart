// The 3D views on the web took the clicks meant for a dialog drawn over them
// (the Family invitation's buttons did nothing).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/router/popup_observer.dart';

void main() {
  testWidgets('knows when a dialog is open, in the shell or above it', (tester) async {
    final inner = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [PopupObserver()],
      home: Navigator(
        key: inner,
        observers: [PopupObserver()],
        onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const Text('page')),
      ),
    ));
    expect(PopupObserver.popupOpen.value, isFalse);
    for (final root in [true, false]) {
      showDialog<void>(
          context: tester.element(find.text('page')),
          useRootNavigator: root,
          builder: (_) => const AlertDialog(title: Text('dialog')));
      await tester.pumpAndSettle();
      expect(PopupObserver.popupOpen.value, isTrue);
      Navigator.of(tester.element(find.text('dialog'))).pop();
      await tester.pumpAndSettle();
      expect(PopupObserver.popupOpen.value, isFalse);
    }
    // An ordinary page is not a popup.
    inner.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('next')));
    await tester.pumpAndSettle();
    expect(PopupObserver.popupOpen.value, isFalse);
  });
}
