import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/widgets/elastic_press.dart';

void main() {
  group('InfElasticPress.rubberBand', () {
    test('returns 0 at zero delta or non-positive limit', () {
      expect(InfElasticPress.rubberBand(0, 14), 0);
      expect(InfElasticPress.rubberBand(10, 0), 0);
      expect(InfElasticPress.rubberBand(-10, -5), 0);
    });

    test('is antisymmetric around zero', () {
      for (final delta in [1.0, 5.0, 20.0, 100.0]) {
        expect(
          InfElasticPress.rubberBand(-delta, 14),
          closeTo(-InfElasticPress.rubberBand(delta, 14), 1e-12),
        );
      }
    });

    test('increases monotonically and saturates strictly below limit', () {
      const limit = 14.0;
      var prev = 0.0;
      for (final delta in [1.0, 5.0, 15.0, 40.0, 100.0, 500.0]) {
        final value = InfElasticPress.rubberBand(delta, limit);
        expect(value, greaterThan(prev));
        expect(value, lessThan(limit));
        prev = value;
      }
      expect(prev, greaterThan(limit * 0.99));
    });
  });

  group('InfElasticPress widget', () {
    testWidgets('handles press, drag past edges, and release without exceptions', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: InfElasticPress(
                child: SizedBox(width: 200, height: 120, child: Text('Menu')),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.text('Menu'));
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 50));

      await gesture.moveTo(center + const Offset(160, 120));
      await tester.pump(const Duration(milliseconds: 50));

      final transform = tester.widget<Transform>(
        find.descendant(
          of: find.byType(InfElasticPress),
          matching: find.byType(Transform),
        ),
      );
      expect(transform.transform.getTranslation().x, greaterThan(0));
      expect(transform.transform.getTranslation().y, greaterThan(0));

      await gesture.up();
      await tester.pumpAndSettle();

      final settled = tester.widget<Transform>(
        find.descendant(
          of: find.byType(InfElasticPress),
          matching: find.byType(Transform),
        ),
      );
      expect(settled.transform.getTranslation().x, closeTo(0, 1e-3));
      expect(settled.transform.getTranslation().y, closeTo(0, 1e-3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('maybeOf returns a handle that drives press, drag, and release', (tester) async {
      InfElasticPressHandle? handle;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: InfElasticPress(
                child: Builder(
                  builder: (context) {
                    handle = InfElasticPress.maybeOf(context);
                    return const SizedBox(width: 200, height: 100, child: Text('Target'));
                  },
                ),
              ),
            ),
          ),
        ),
      );

      expect(handle, isNotNull);
      final center = tester.getCenter(find.text('Target'));
      handle!.press(center);
      await tester.pump(const Duration(milliseconds: 40));

      handle!.drag(center + const Offset(0, 180));
      await tester.pump(const Duration(milliseconds: 16));

      final pulled = tester.widget<Transform>(
        find.descendant(
          of: find.byType(InfElasticPress),
          matching: find.byType(Transform),
        ),
      );
      expect(pulled.transform.getTranslation().y, greaterThan(0));

      handle!.release();
      await tester.pumpAndSettle();

      final released = tester.widget<Transform>(
        find.descendant(
          of: find.byType(InfElasticPress),
          matching: find.byType(Transform),
        ),
      );
      expect(released.transform.getTranslation().y, closeTo(0, 1e-3));
      expect(tester.takeException(), isNull);
    });
  });
}
