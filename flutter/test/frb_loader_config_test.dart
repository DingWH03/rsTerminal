import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('FRB generated bindings load the rust_lib_rsterm dynamic library', () {
    // flutter_rust_bridge derives the stem through `cargo metadata` and falls
    // back to UNKNOWN when metadata cannot be resolved (for example an
    // offline cache missing a platform dependency). Shipping that fallback
    // makes RustLib.init() fail before runApp(), leaving a windowless process.
    final source = File(
      'lib/src/rust/frb_generated.dart',
    ).readAsStringSync();
    expect(source, contains("stem: 'rust_lib_rsterm'"));
    expect(source, isNot(contains("stem: 'UNKNOWN'")));
    expect(source, isNot(contains("ioDirectory: 'UNKNOWN'")));
  });
}
