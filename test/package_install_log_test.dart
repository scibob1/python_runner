import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/application/package_controller.dart';
import 'package:python_runner/runtime/runtime_package.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/package_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('failed install log is kept for copying', () async {
    final repository = FakePackageRepository(
      packages: const [],
      installResult: const PackageInstallResult(
        success: false,
        message: '安装失败: requests',
      ),
    );
    final container = buildPackageContainer(repository: repository);
    addTearDown(container.dispose);
    container.read(packageControllerProvider);

    await container
        .read(packageControllerProvider.notifier)
        .install('requests');
    await Future<void>.delayed(
      PackageController.installLogClearDelay +
          const Duration(milliseconds: 50),
    );

    expect(container.read(packageControllerProvider).installLog, isNotEmpty);
  });
}
