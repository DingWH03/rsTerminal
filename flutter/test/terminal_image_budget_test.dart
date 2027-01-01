import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/terminal/terminal_image_budget.dart';

void main() {
  test('global decoded image pixel budget reserves and releases', () {
    TerminalImagePixelBudget.configure(
      maxPixels: TerminalImagePixelBudget.defaultMaxPixels,
      reset: true,
    );
    addTearDown(() {
      TerminalImagePixelBudget.configure(
        maxPixels: TerminalImagePixelBudget.defaultMaxPixels,
        reset: true,
      );
    });
    TerminalImagePixelBudget.configure(maxPixels: 100, reset: true);
    expect(TerminalImagePixelBudget.tryReserve(60), isTrue);
    expect(TerminalImagePixelBudget.usedPixels, 60);
    expect(TerminalImagePixelBudget.tryReserve(50), isFalse);
    expect(TerminalImagePixelBudget.usedPixels, 60);
    TerminalImagePixelBudget.release(35);
    expect(TerminalImagePixelBudget.usedPixels, 25);
    expect(TerminalImagePixelBudget.tryReserve(75), isTrue);
    expect(TerminalImagePixelBudget.usedPixels, 100);
    TerminalImagePixelBudget.release(1000);
    expect(TerminalImagePixelBudget.usedPixels, 0);
  });
}
