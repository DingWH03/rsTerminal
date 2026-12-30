import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../rust/api/types.dart';
import 'app_controller.dart';
import 'app_log.dart';
import 'editor_ipc_codec.dart';

export 'editor_ipc_codec.dart';

part 'editor_ipc_client.dart';
part 'editor_ipc_server.dart';

const String _ipcFile = 'editor-ipc.json';

String editorEndpointPath(String configDir) {
  if (configDir.isEmpty) return _ipcFile;
  final sep = Platform.pathSeparator;
  return configDir.endsWith(sep)
      ? '$configDir$_ipcFile'
      : '$configDir$sep$_ipcFile';
}
