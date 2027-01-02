import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/proot_debug_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('off adds nothing to the environment', () {
    expect(prootDebugEnvironment(ProotDebugLevel.off), isEmpty);
  });

  test('brief and detailed set PROOT_VERBOSE', () {
    expect(prootDebugEnvironment(ProotDebugLevel.brief), {'PROOT_VERBOSE': '1'});
    expect(
      prootDebugEnvironment(ProotDebugLevel.detailed),
      {'PROOT_VERBOSE': '3'},
    );
  });

  test('the level is off by default and remembered once chosen', () async {
    expect(await ProotDebugPrefs.load(), ProotDebugLevel.off);
    await ProotDebugPrefs.save(ProotDebugLevel.detailed);
    expect(await ProotDebugPrefs.load(), ProotDebugLevel.detailed);
    await ProotDebugPrefs.save(ProotDebugLevel.off);
    expect(await ProotDebugPrefs.load(), ProotDebugLevel.off);
  });
}
