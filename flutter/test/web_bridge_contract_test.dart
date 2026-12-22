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
      r'^\s*"([A-Za-z0-9]+)"\s*=>',
      multiLine: true,
    ).allMatches(rpc).map((m) => m.group(1)!).toSet();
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
}
