import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<Object?> sent;
  setUp(() {
    sent = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') sent.add(call.arguments);
      return null;
    });
  });
  tearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  test('each feel sends its built-in haptic', () async {
    await AppHaptics.tick();
    await AppHaptics.light();
    await AppHaptics.medium();
    expect(sent, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
    ]);
  });

  test('success is a medium tap, then a light one', () async {
    await AppHaptics.success();
    expect(sent, [
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.lightImpact',
    ]);
  });

  test('a failing haptic never breaks the action', () async {
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      throw PlatformException(code: 'no_vibrator');
    });
    await expectLater(AppHaptics.medium(), completes);
    await expectLater(AppHaptics.success(), completes);
  });
}
