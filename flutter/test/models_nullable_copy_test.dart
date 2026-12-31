import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/rust/api/types.dart';

void main() {
  test(
    'ConnectionData.copyWith can clear nullable fields with explicit null',
    () {
      final original = ConnectionData(
        id: 'c1',
        name: 'Box',
        connType: 'ssh',
        favorite: false,
        shell: '/bin/bash',
        workingDir: '/tmp',
        sshHost: 'example.com',
        sshUser: 'alice',
        authUserId: 'u1',
        sshPort: 2222,
        bleDevice: 'dev',
        portForwards: const [],
        hasSshPassword: false,
        envVars: const [],
      );
      final cleared = original.copyWith(
        shell: null,
        workingDir: null,
        sshUser: null,
        authUserId: null,
        sshPort: null,
        bleDevice: null,
      );
      expect(cleared.shell, isNull);
      expect(cleared.workingDir, isNull);
      expect(cleared.sshUser, isNull);
      expect(cleared.authUserId, isNull);
      expect(cleared.sshPort, isNull);
      expect(cleared.bleDevice, isNull);
      expect(cleared.sshHost, 'example.com');
      // Omitting a field preserves it.
      expect(original.copyWith(name: 'Other').sshHost, 'example.com');
    },
  );

  test('newProfile defaults to function key layout', () {
    expect(newProfile().keyboardMode, 'special');
  });

  test('UserData.copyWith can clear nullable fields', () {
    final user = UserData(
      id: 'u1',
      name: 'Alice',
      username: 'alice',
      password: 'secret',
      hasPassword: true,
      sshKeyId: 'key1',
    );
    final cleared = user.copyWith(password: null, sshKeyId: null);
    expect(cleared.password, isNull);
    expect(cleared.sshKeyId, isNull);
    expect(cleared.username, 'alice');
  });
}
