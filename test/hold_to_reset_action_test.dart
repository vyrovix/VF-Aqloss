import 'package:aqloss/widgets/hold_to_reset_action.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('releasing before one second cancels the reset', (tester) async {
    var resetCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldToResetButton(
              accentColor: Colors.deepPurple,
              onReset: () {
                resetCount++;
              },
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Reset')),
    );
    // Start the ticker before advancing fake time. Without this initial frame,
    // the first pump establishes the ticker's start timestamp rather than
    // advancing the animation by the requested duration.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final progressFill = tester.widget<FractionallySizedBox>(
      find.byType(FractionallySizedBox),
    );
    expect(progressFill.widthFactor, closeTo(0.5, 0.03));

    await tester.pump(const Duration(milliseconds: 499));
    expect(resetCount, 0);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(resetCount, 0);
  });

  testWidgets('holding continuously for one second triggers one reset', (
    tester,
  ) async {
    var resetCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldToResetButton(
              accentColor: Colors.deepPurple,
              onReset: () {
                resetCount++;
              },
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Reset')),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(resetCount, 1);

    await tester.pump(const Duration(seconds: 2));
    expect(resetCount, 1);

    await gesture.up();
    await tester.pump();
    expect(resetCount, 1);
  });

  testWidgets('moving outside the button cancels the hold', (tester) async {
    var resetCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldToResetButton(
              accentColor: Colors.deepPurple,
              onReset: () {
                resetCount++;
              },
            ),
          ),
        ),
      ),
    );

    final button = find.ancestor(
      of: find.text('Reset'),
      matching: find.byWidgetPredicate(
        (widget) => widget is Listener && widget.onPointerMove != null,
      ),
    );
    // The label occupies only the center of the button. Use the Listener's
    // full hit-test bounds so the pointer really leaves the button surface.
    final buttonRect = tester.getRect(button);
    final gesture = await tester.startGesture(buttonRect.center);
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(Offset(buttonRect.left - 20, buttonRect.center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();
    await tester.pump();

    expect(resetCount, 0);
  });

  testWidgets('cancelling the pointer resets progress without activation', (
    tester,
  ) async {
    var resetCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldToResetButton(
              accentColor: Colors.deepPurple,
              onReset: () {
                resetCount++;
              },
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Reset')),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.cancel();
    await tester.pump(const Duration(milliseconds: 600));

    expect(resetCount, 0);
  });
}
