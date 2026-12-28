import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every Flutter web bridge RPC exists on the Rust server', () {
    final bridge = File('lib/src/app/bridge_web.dart').readAsStringSync();
    final rpc = File('../crates/rsterm-server/src/rpc.rs').readAsStringSync();
    final bridgeMethods = RegExp(r"_(?:rpc|fire)\('([A-Za-z0-9]+)'")
        .allMatches(bridge)
        .map((m) => m.group(1)!)
        .toSet();
    final rpcMethods = RegExp(
      r'^\s*"([A-Za-z0-9]+)"\s*=>|if method == "([A-Za-z0-9]+)"',
      multiLine: true,
    ).allMatches(rpc).map((m) => (m.group(1) ?? m.group(2))!).toSet();
    expect(bridgeMethods.length, greaterThan(80));
    expect(rpcMethods.length, greaterThanOrEqualTo(bridgeMethods.length));
    final missing = bridgeMethods.difference(rpcMethods).toList()..sort();
    expect(
      missing,
      isEmpty,
      reason:
          'bridge_web.dart calls RPC methods missing from server rpc.rs: '
          '$missing',
    );
  });

  test('native and web bridges share the generated contract', () {
    for (final path in [
      'lib/src/app/bridge_io.dart',
      'lib/src/app/bridge_web.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        contains('class Bridge extends BridgeContract'),
        reason: '$path must implement the shared BridgeContract',
      );
    }
    final contract = File('lib/src/app/bridge_contract.dart')
        .readAsStringSync();
    expect(contract, contains('abstract class BridgeContract'));
  });

  test('web opens external links in the browser instead of the server', () {
    final bridge = File('lib/src/app/bridge_web.dart').readAsStringSync();
    final rpc = File('../crates/rsterm-server/src/rpc.rs').readAsStringSync();
    expect(bridge, isNot(contains("_rpc('openExternalUrl'")));
    expect(bridge, contains('web.window.open'));
    expect(rpc, isNot(contains('"openExternalUrl"')));
  });

  test('Android entry point handles links and diagnostics sharing', () {
    final activity = File(
      'android/app/src/main/kotlin/com/dingvero/rsterminal/MainActivity.kt',
    ).readAsStringSync();
    expect(activity, contains('"openExternalUrl"'));
    expect(activity, contains('"shareDiagnosticsFile"'));
    expect(activity, contains('FileProvider.getUriForFile'));
    expect(activity, contains('Intent.ACTION_VIEW'));
  });
}
