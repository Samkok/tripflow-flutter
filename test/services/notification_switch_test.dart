import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/services/notification_service.dart';

void main() {
  test(
      'the switch is on when the phone allows it and VoyZa was not '
      'switched off', () {
    bool on(bool granted, bool optedOut) => NotificationService.switchOn(
        systemGranted: granted, optedOut: optedOut);
    expect(on(true, false), isTrue);
    expect(on(true, true), isFalse); // switched off in VoyZa
    expect(on(false, false), isFalse); // phone blocks or has not asked yet
    expect(on(false, true), isFalse);
  });

  test('a fresh install is not switched off', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await NotificationService.isOptedOut(), isFalse);
  });

  test('the old "notifications_enabled = false" no longer keeps it off',
      () async {
    // Older builds saved this whenever Settings opened before the phone's
    // prompt, so people who then tapped Allow still saw the switch off.
    SharedPreferences.setMockInitialValues({'notifications_enabled': false});
    expect(await NotificationService.isOptedOut(), isFalse);
    expect(
        NotificationService.switchOn(
            systemGranted: true,
            optedOut: await NotificationService.isOptedOut()),
        isTrue);
  });

  test('switching off in VoyZa is remembered', () async {
    SharedPreferences.setMockInitialValues(
        {'notifications_opted_out_v2': true});
    expect(await NotificationService.isOptedOut(), isTrue);
  });
}
