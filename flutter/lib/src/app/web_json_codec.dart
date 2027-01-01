// Generated transport codec for the Flutter web bridge. Keep in sync with
// flutter/lib/src/rust/api/types.dart (all DTOs are camelCase JSON).
// Regenerate with: python3 scripts/generate_web_codec.py
// ignore_for_file: unnecessary_cast, unnecessary_non_null_assertion
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;

import '../rust/api/types.dart';

AppCapabilities decodeAppCapabilities(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return AppCapabilities(
    localTerminal: (m['localTerminal'] as bool? ?? false),
    ssh: (m['ssh'] as bool? ?? false),
    serial: (m['serial'] as bool? ?? false),
    ble: (m['ble'] as bool? ?? false),
    platform: (m['platform'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeAppCapabilities(AppCapabilities value) => {
  'localTerminal': value.localTerminal,
  'ssh': value.ssh,
  'serial': value.serial,
  'ble': value.ble,
  'platform': value.platform,
};

BootstrapData decodeBootstrapData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return BootstrapData(
    appVersion: (m['appVersion'] as String? ?? ''),
    configDir: (m['configDir'] as String? ?? ''),
    homeDir: (m['homeDir'] as String? ?? ''),
    defaultShell: (m['defaultShell'] as String? ?? ''),
    capabilities: decodeAppCapabilities(m['capabilities']),
    prefs: decodePrefsData(m['prefs']),
    profiles: ((m['profiles'] as List?) ?? const [])
        .map((e) => decodeProfileData(e))
        .toList(growable: false),
    connections: ((m['connections'] as List?) ?? const [])
        .map((e) => decodeConnectionData(e))
        .toList(growable: false),
    commands: ((m['commands'] as List?) ?? const [])
        .map((e) => decodeCommandData(e))
        .toList(growable: false),
    users: ((m['users'] as List?) ?? const [])
        .map((e) => decodeUserData(e))
        .toList(growable: false),
    sshKeys: ((m['sshKeys'] as List?) ?? const [])
        .map((e) => decodeSshKeyData(e))
        .toList(growable: false),
    syntaxPaletteDark: decodeSyntaxPaletteData(m['syntaxPaletteDark']),
    syntaxPaletteLight: decodeSyntaxPaletteData(m['syntaxPaletteLight']),
    dbEncrypted: (m['dbEncrypted'] as bool? ?? false),
  );
}

Map<String, dynamic> encodeBootstrapData(BootstrapData value) => {
  'appVersion': value.appVersion,
  'configDir': value.configDir,
  'homeDir': value.homeDir,
  'defaultShell': value.defaultShell,
  'capabilities': encodeAppCapabilities(value.capabilities),
  'prefs': encodePrefsData(value.prefs),
  'profiles': value.profiles
      .map((e) => encodeProfileData(e))
      .toList(growable: false),
  'connections': value.connections
      .map((e) => encodeConnectionData(e))
      .toList(growable: false),
  'commands': value.commands
      .map((e) => encodeCommandData(e))
      .toList(growable: false),
  'users': value.users.map((e) => encodeUserData(e)).toList(growable: false),
  'sshKeys': value.sshKeys
      .map((e) => encodeSshKeyData(e))
      .toList(growable: false),
  'syntaxPaletteDark': encodeSyntaxPaletteData(value.syntaxPaletteDark),
  'syntaxPaletteLight': encodeSyntaxPaletteData(value.syntaxPaletteLight),
  'dbEncrypted': value.dbEncrypted,
};

SyntaxPaletteData decodeSyntaxPaletteData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SyntaxPaletteData(
    keyword: ((m['keyword'] as num?)?.toInt() ?? 0),
    typeName: ((m['typeName'] as num?)?.toInt() ?? 0),
    string: ((m['string'] as num?)?.toInt() ?? 0),
    comment: ((m['comment'] as num?)?.toInt() ?? 0),
    number: ((m['number'] as num?)?.toInt() ?? 0),
    operatorColor: ((m['operatorColor'] as num?)?.toInt() ?? 0),
    bracket: ((m['bracket'] as num?)?.toInt() ?? 0),
    key: ((m['key'] as num?)?.toInt() ?? 0),
    logError: ((m['logError'] as num?)?.toInt() ?? 0),
    logWarning: ((m['logWarning'] as num?)?.toInt() ?? 0),
    logInfo: ((m['logInfo'] as num?)?.toInt() ?? 0),
    logSuccess: ((m['logSuccess'] as num?)?.toInt() ?? 0),
    logDebug: ((m['logDebug'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodeSyntaxPaletteData(SyntaxPaletteData value) => {
  'keyword': value.keyword,
  'typeName': value.typeName,
  'string': value.string,
  'comment': value.comment,
  'number': value.number,
  'operatorColor': value.operatorColor,
  'bracket': value.bracket,
  'key': value.key,
  'logError': value.logError,
  'logWarning': value.logWarning,
  'logInfo': value.logInfo,
  'logSuccess': value.logSuccess,
  'logDebug': value.logDebug,
};

ShortcutData decodeShortcutData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return ShortcutData(
    action: (m['action'] as String? ?? ''),
    chord: (m['chord'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeShortcutData(ShortcutData value) => {
  'action': value.action,
  'chord': value.chord,
};

PrefsData decodePrefsData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return PrefsData(
    language: (m['language'] as String? ?? ''),
    uiTheme: (m['uiTheme'] as String? ?? ''),
    inputMode: (m['inputMode'] as String? ?? ''),
    monitorRemoteFiles: (m['monitorRemoteFiles'] as bool? ?? false),
    checkUpdates: (m['checkUpdates'] as bool? ?? false),
    updateCheckPrompted: (m['updateCheckPrompted'] as bool? ?? false),
    textOpenMode: (m['textOpenMode'] as String? ?? ''),
    editorFontSize: ((m['editorFontSize'] as num?)?.toDouble() ?? 0.0),
    editorShowSearch: (m['editorShowSearch'] as bool? ?? false),
    editorWordWrap: (m['editorWordWrap'] as bool? ?? false),
    editorSearchWidth: ((m['editorSearchWidth'] as num?)?.toDouble() ?? 0.0),
    fileViewMode: (m['fileViewMode'] as String? ?? ''),
    filePaneLayout: (m['filePaneLayout'] as String? ?? ''),
    fileShowHidden: (m['fileShowHidden'] as bool? ?? false),
    terminalStatusBar: (m['terminalStatusBar'] as bool? ?? false),
    terminalAutoHighlight: (m['terminalAutoHighlight'] as bool? ?? false),
    terminalConfirmCopy: (m['terminalConfirmCopy'] as bool? ?? false),
    terminalConfirmPaste: (m['terminalConfirmPaste'] as bool? ?? false),
    fileDragMode: (m['fileDragMode'] as String? ?? ''),
    paneAccentColors: Uint32List.fromList(
      (m['paneAccentColors'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(growable: false),
    ),
    functionPaneWidth: m['functionPaneWidth'] == null
        ? null
        : (((m['functionPaneWidth'] as num?)?.toDouble() ?? 0.0)),
    configDir: (m['configDir'] as String? ?? ''),
    shortcuts: ((m['shortcuts'] as List?) ?? const [])
        .map((e) => decodeShortcutData(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodePrefsData(PrefsData value) => {
  'language': value.language,
  'uiTheme': value.uiTheme,
  'inputMode': value.inputMode,
  'monitorRemoteFiles': value.monitorRemoteFiles,
  'checkUpdates': value.checkUpdates,
  'updateCheckPrompted': value.updateCheckPrompted,
  'textOpenMode': value.textOpenMode,
  'editorFontSize': value.editorFontSize,
  'editorShowSearch': value.editorShowSearch,
  'editorWordWrap': value.editorWordWrap,
  'editorSearchWidth': value.editorSearchWidth,
  'fileViewMode': value.fileViewMode,
  'filePaneLayout': value.filePaneLayout,
  'fileShowHidden': value.fileShowHidden,
  'terminalStatusBar': value.terminalStatusBar,
  'terminalAutoHighlight': value.terminalAutoHighlight,
  'terminalConfirmCopy': value.terminalConfirmCopy,
  'terminalConfirmPaste': value.terminalConfirmPaste,
  'fileDragMode': value.fileDragMode,
  'paneAccentColors': value.paneAccentColors.toList(growable: false),
  'functionPaneWidth': value.functionPaneWidth == null
      ? null
      : (value.functionPaneWidth),
  'configDir': value.configDir,
  'shortcuts': value.shortcuts
      .map((e) => encodeShortcutData(e))
      .toList(growable: false),
};

ConnectionData decodeConnectionData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  final sshPassword = m['sshPassword'] == null
      ? null
      : ((m['sshPassword'] as String? ?? ''));
  final hasSshPassword =
      m['hasSshPassword'] as bool? ??
      (sshPassword != null && sshPassword.isNotEmpty);
  return ConnectionData(
    id: (m['id'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    connType: (m['connType'] as String? ?? ''),
    favorite: (m['favorite'] as bool? ?? false),
    lastConnected: m['lastConnected'] == null
        ? null
        : ((m['lastConnected'] as String? ?? '')),
    shell: m['shell'] == null ? null : ((m['shell'] as String? ?? '')),
    workingDir: m['workingDir'] == null
        ? null
        : ((m['workingDir'] as String? ?? '')),
    sshHost: m['sshHost'] == null ? null : ((m['sshHost'] as String? ?? '')),
    sshPort: m['sshPort'] == null
        ? null
        : (((m['sshPort'] as num?)?.toInt() ?? 0)),
    sshUser: m['sshUser'] == null ? null : ((m['sshUser'] as String? ?? '')),
    proxyJump: m['proxyJump'] == null
        ? null
        : ((m['proxyJump'] as String? ?? '')),
    portForwards: ((m['portForwards'] as List?) ?? const [])
        .map((e) => decodePortForwardData(e))
        .toList(growable: false),
    sshPassword: sshPassword,
    hasSshPassword: hasSshPassword,
    authUserId: m['authUserId'] == null
        ? null
        : ((m['authUserId'] as String? ?? '')),
    profileId: m['profileId'] == null
        ? null
        : ((m['profileId'] as String? ?? '')),
    envVars: ((m['envVars'] as List?) ?? const [])
        .map((e) => decodeEnvVarData(e))
        .toList(growable: false),
    serialPort: m['serialPort'] == null
        ? null
        : ((m['serialPort'] as String? ?? '')),
    serialBaud: m['serialBaud'] == null
        ? null
        : (((m['serialBaud'] as num?)?.toInt() ?? 0)),
    bleDevice: m['bleDevice'] == null
        ? null
        : ((m['bleDevice'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeConnectionData(ConnectionData value) => {
  'id': value.id,
  'name': value.name,
  'connType': value.connType,
  'favorite': value.favorite,
  'lastConnected': value.lastConnected == null ? null : (value.lastConnected),
  'shell': value.shell == null ? null : (value.shell),
  'workingDir': value.workingDir == null ? null : (value.workingDir),
  'sshHost': value.sshHost == null ? null : (value.sshHost),
  'sshPort': value.sshPort == null ? null : (value.sshPort),
  'sshUser': value.sshUser == null ? null : (value.sshUser),
  'proxyJump': value.proxyJump == null ? null : (value.proxyJump),
  'portForwards': value.portForwards
      .map((e) => encodePortForwardData(e))
      .toList(growable: false),
  'sshPassword': value.sshPassword == null ? null : (value.sshPassword),
  'hasSshPassword': value.hasSshPassword,
  'authUserId': value.authUserId == null ? null : (value.authUserId),
  'profileId': value.profileId == null ? null : (value.profileId),
  'envVars': value.envVars
      .map((e) => encodeEnvVarData(e))
      .toList(growable: false),
  'serialPort': value.serialPort == null ? null : (value.serialPort),
  'serialBaud': value.serialBaud == null ? null : (value.serialBaud),
  'bleDevice': value.bleDevice == null ? null : (value.bleDevice),
};

PortForwardData decodePortForwardData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return PortForwardData(
    kind: (m['kind'] as String? ?? ''),
    bindHost: (m['bindHost'] as String? ?? ''),
    bindPort: ((m['bindPort'] as num?)?.toInt() ?? 0),
    targetHost: (m['targetHost'] as String? ?? ''),
    targetPort: ((m['targetPort'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodePortForwardData(PortForwardData value) => {
  'kind': value.kind,
  'bindHost': value.bindHost,
  'bindPort': value.bindPort,
  'targetHost': value.targetHost,
  'targetPort': value.targetPort,
};

EnvVarData decodeEnvVarData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return EnvVarData(
    key: (m['key'] as String? ?? ''),
    value: (m['value'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeEnvVarData(EnvVarData value) => {
  'key': value.key,
  'value': value.value,
};

ThemeColors decodeThemeColors(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return ThemeColors(
    bg: ((m['bg'] as num?)?.toInt() ?? 0),
    fg: ((m['fg'] as num?)?.toInt() ?? 0),
    cursor: ((m['cursor'] as num?)?.toInt() ?? 0),
    selection: ((m['selection'] as num?)?.toInt() ?? 0),
    scrollbarThumb: ((m['scrollbarThumb'] as num?)?.toInt() ?? 0),
    scrollbarThumbHover: ((m['scrollbarThumbHover'] as num?)?.toInt() ?? 0),
    black: ((m['black'] as num?)?.toInt() ?? 0),
    red: ((m['red'] as num?)?.toInt() ?? 0),
    green: ((m['green'] as num?)?.toInt() ?? 0),
    yellow: ((m['yellow'] as num?)?.toInt() ?? 0),
    blue: ((m['blue'] as num?)?.toInt() ?? 0),
    magenta: ((m['magenta'] as num?)?.toInt() ?? 0),
    cyan: ((m['cyan'] as num?)?.toInt() ?? 0),
    white: ((m['white'] as num?)?.toInt() ?? 0),
    brightBlack: ((m['brightBlack'] as num?)?.toInt() ?? 0),
    brightRed: ((m['brightRed'] as num?)?.toInt() ?? 0),
    brightGreen: ((m['brightGreen'] as num?)?.toInt() ?? 0),
    brightYellow: ((m['brightYellow'] as num?)?.toInt() ?? 0),
    brightBlue: ((m['brightBlue'] as num?)?.toInt() ?? 0),
    brightMagenta: ((m['brightMagenta'] as num?)?.toInt() ?? 0),
    brightCyan: ((m['brightCyan'] as num?)?.toInt() ?? 0),
    brightWhite: ((m['brightWhite'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodeThemeColors(ThemeColors value) => {
  'bg': value.bg,
  'fg': value.fg,
  'cursor': value.cursor,
  'selection': value.selection,
  'scrollbarThumb': value.scrollbarThumb,
  'scrollbarThumbHover': value.scrollbarThumbHover,
  'black': value.black,
  'red': value.red,
  'green': value.green,
  'yellow': value.yellow,
  'blue': value.blue,
  'magenta': value.magenta,
  'cyan': value.cyan,
  'white': value.white,
  'brightBlack': value.brightBlack,
  'brightRed': value.brightRed,
  'brightGreen': value.brightGreen,
  'brightYellow': value.brightYellow,
  'brightBlue': value.brightBlue,
  'brightMagenta': value.brightMagenta,
  'brightCyan': value.brightCyan,
  'brightWhite': value.brightWhite,
};

ProfileData decodeProfileData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return ProfileData(
    id: (m['id'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    description: (m['description'] as String? ?? ''),
    terminalFont: (m['terminalFont'] as String? ?? ''),
    fontSize: ((m['fontSize'] as num?)?.toDouble() ?? 0.0),
    lineSpacing: ((m['lineSpacing'] as num?)?.toDouble() ?? 0.0),
    cellWidthScale: ((m['cellWidthScale'] as num?)?.toDouble() ?? 0.0),
    theme: decodeThemeColors(m['theme']),
    cursorStyle: (m['cursorStyle'] as String? ?? ''),
    boldIsBright: (m['boldIsBright'] as bool? ?? false),
    scrollbackLines: ((m['scrollbackLines'] as num?)?.toInt() ?? 0),
    terminalType: (m['terminalType'] as String? ?? ''),
    bell: (m['bell'] as String? ?? ''),
    enableBracketedPaste: (m['enableBracketedPaste'] as bool? ?? false),
    enableSgrMouse: (m['enableSgrMouse'] as bool? ?? false),
    autoWrap: (m['autoWrap'] as bool? ?? false),
    wordSeparators: (m['wordSeparators'] as String? ?? ''),
    keyboardMode: (m['keyboardMode'] as String? ?? ''),
    isDefault: (m['isDefault'] as bool? ?? false),
  );
}

Map<String, dynamic> encodeProfileData(ProfileData value) => {
  'id': value.id,
  'name': value.name,
  'description': value.description,
  'terminalFont': value.terminalFont,
  'fontSize': value.fontSize,
  'lineSpacing': value.lineSpacing,
  'cellWidthScale': value.cellWidthScale,
  'theme': encodeThemeColors(value.theme),
  'cursorStyle': value.cursorStyle,
  'boldIsBright': value.boldIsBright,
  'scrollbackLines': value.scrollbackLines,
  'terminalType': value.terminalType,
  'bell': value.bell,
  'enableBracketedPaste': value.enableBracketedPaste,
  'enableSgrMouse': value.enableSgrMouse,
  'autoWrap': value.autoWrap,
  'wordSeparators': value.wordSeparators,
  'keyboardMode': value.keyboardMode,
  'isDefault': value.isDefault,
};

UserData decodeUserData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  final password = m['password'] == null
      ? null
      : ((m['password'] as String? ?? ''));
  final hasPassword =
      m['hasPassword'] as bool? ?? (password != null && password.isNotEmpty);
  return UserData(
    id: (m['id'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    username: (m['username'] as String? ?? ''),
    password: password,
    hasPassword: hasPassword,
    sshKeyId: m['sshKeyId'] == null ? null : ((m['sshKeyId'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeUserData(UserData value) => {
  'id': value.id,
  'name': value.name,
  'username': value.username,
  'password': value.password == null ? null : (value.password),
  'hasPassword': value.hasPassword,
  'sshKeyId': value.sshKeyId == null ? null : (value.sshKeyId),
};

SshKeyData decodeSshKeyData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SshKeyData(
    id: (m['id'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    algorithm: (m['algorithm'] as String? ?? ''),
    fingerprint: (m['fingerprint'] as String? ?? ''),
    publicKey: (m['publicKey'] as String? ?? ''),
    encrypted: (m['encrypted'] as bool? ?? false),
    passphraseSaved: (m['passphraseSaved'] as bool? ?? false),
    passphraseReady: (m['passphraseReady'] as bool? ?? false),
  );
}

Map<String, dynamic> encodeSshKeyData(SshKeyData value) => {
  'id': value.id,
  'name': value.name,
  'algorithm': value.algorithm,
  'fingerprint': value.fingerprint,
  'publicKey': value.publicKey,
  'encrypted': value.encrypted,
  'passphraseSaved': value.passphraseSaved,
  'passphraseReady': value.passphraseReady,
};

SystemSshKeyData decodeSystemSshKeyData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SystemSshKeyData(
    path: (m['path'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    publicKey: m['publicKey'] == null
        ? null
        : ((m['publicKey'] as String? ?? '')),
    fingerprint: m['fingerprint'] == null
        ? null
        : ((m['fingerprint'] as String? ?? '')),
    hasPublicKey: (m['hasPublicKey'] as bool? ?? false),
  );
}

Map<String, dynamic> encodeSystemSshKeyData(SystemSshKeyData value) => {
  'path': value.path,
  'name': value.name,
  'publicKey': value.publicKey == null ? null : (value.publicKey),
  'fingerprint': value.fingerprint == null ? null : (value.fingerprint),
  'hasPublicKey': value.hasPublicKey,
};

CommandData decodeCommandData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return CommandData(
    id: (m['id'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    command: (m['command'] as String? ?? ''),
    autoExecute: (m['autoExecute'] as bool? ?? false),
    sortOrder: PlatformInt64Util.from((m['sortOrder'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodeCommandData(CommandData value) => {
  'id': value.id,
  'name': value.name,
  'command': value.command,
  'autoExecute': value.autoExecute,
  'sortOrder': int.parse(value.sortOrder.toString()),
};

PortInfo decodePortInfo(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return PortInfo(
    port: ((m['port'] as num?)?.toInt() ?? 0),
    name: (m['name'] as String? ?? ''),
    kind: (m['kind'] as String? ?? ''),
    readOnly: (m['readOnly'] as bool? ?? false),
    writeOnly: (m['writeOnly'] as bool? ?? false),
    unread: ((m['unread'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodePortInfo(PortInfo value) => {
  'port': value.port,
  'name': value.name,
  'kind': value.kind,
  'readOnly': value.readOnly,
  'writeOnly': value.writeOnly,
  'unread': value.unread,
};

SessionInfo decodeSessionInfo(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SessionInfo(
    id: (m['id'] as String? ?? ''),
    number: ((m['number'] as num?)?.toInt() ?? 0),
    kind: (m['kind'] as String? ?? ''),
    label: (m['label'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    host: m['host'] == null ? null : ((m['host'] as String? ?? '')),
    activity: m['activity'] == null ? null : ((m['activity'] as String? ?? '')),
    connType: (m['connType'] as String? ?? ''),
    savedConnectionId: m['savedConnectionId'] == null
        ? null
        : ((m['savedConnectionId'] as String? ?? '')),
    profileId: m['profileId'] == null
        ? null
        : ((m['profileId'] as String? ?? '')),
    state: (m['state'] as String? ?? ''),
    disconnectMessage: m['disconnectMessage'] == null
        ? null
        : ((m['disconnectMessage'] as String? ?? '')),
    unread: ((m['unread'] as num?)?.toInt() ?? 0),
    ports: ((m['ports'] as List?) ?? const [])
        .map((e) => decodePortInfo(e))
        .toList(growable: false),
    activePort: ((m['activePort'] as num?)?.toInt() ?? 0),
    cwd: m['cwd'] == null ? null : ((m['cwd'] as String? ?? '')),
    title: (m['title'] as String? ?? ''),
    keyInstallCommand: m['keyInstallCommand'] == null
        ? null
        : ((m['keyInstallCommand'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeSessionInfo(SessionInfo value) => {
  'id': value.id,
  'number': value.number,
  'kind': value.kind,
  'label': value.label,
  'name': value.name,
  'host': value.host == null ? null : (value.host),
  'activity': value.activity == null ? null : (value.activity),
  'connType': value.connType,
  'savedConnectionId': value.savedConnectionId == null
      ? null
      : (value.savedConnectionId),
  'profileId': value.profileId == null ? null : (value.profileId),
  'state': value.state,
  'disconnectMessage': value.disconnectMessage == null
      ? null
      : (value.disconnectMessage),
  'unread': value.unread,
  'ports': value.ports.map((e) => encodePortInfo(e)).toList(growable: false),
  'activePort': value.activePort,
  'cwd': value.cwd == null ? null : (value.cwd),
  'title': value.title,
  'keyInstallCommand': value.keyInstallCommand == null
      ? null
      : (value.keyInstallCommand),
};

CommandCompletion decodeCommandCompletion(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return CommandCompletion(
    sessionId: (m['sessionId'] as String? ?? ''),
    label: (m['label'] as String? ?? ''),
    connType: (m['connType'] as String? ?? ''),
    exitStatus: m['exitStatus'] == null
        ? null
        : (((m['exitStatus'] as num?)?.toInt() ?? 0)),
    cwd: m['cwd'] == null ? null : ((m['cwd'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeCommandCompletion(CommandCompletion value) => {
  'sessionId': value.sessionId,
  'label': value.label,
  'connType': value.connType,
  'exitStatus': value.exitStatus == null ? null : (value.exitStatus),
  'cwd': value.cwd == null ? null : (value.cwd),
};

HostKeyPromptData decodeHostKeyPromptData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return HostKeyPromptData(
    id: (m['id'] as String? ?? ''),
    host: (m['host'] as String? ?? ''),
    port: ((m['port'] as num?)?.toInt() ?? 0),
    keyType: (m['keyType'] as String? ?? ''),
    fingerprint: (m['fingerprint'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeHostKeyPromptData(HostKeyPromptData value) => {
  'id': value.id,
  'host': value.host,
  'port': value.port,
  'keyType': value.keyType,
  'fingerprint': value.fingerprint,
};

RuntimeDelta decodeRuntimeDelta(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return RuntimeDelta(
    sessions: ((m['sessions'] as List?) ?? const [])
        .map((e) => decodeSessionInfo(e))
        .toList(growable: false),
    sessionsChanged: (m['sessionsChanged'] as bool? ?? false),
    closedIds: ((m['closedIds'] as List?) ?? const [])
        .map((e) => (e as String? ?? ''))
        .toList(growable: false),
    changedIds: ((m['changedIds'] as List?) ?? const [])
        .map((e) => (e as String? ?? ''))
        .toList(growable: false),
    hasTransfers: (m['hasTransfers'] as bool? ?? false),
    commandCompletions: ((m['commandCompletions'] as List?) ?? const [])
        .map((e) => decodeCommandCompletion(e))
        .toList(growable: false),
    fileOpenJobs: ((m['fileOpenJobs'] as List?) ?? const [])
        .map((e) => decodeFileOpenJobData(e))
        .toList(growable: false),
    textEditEvents: ((m['textEditEvents'] as List?) ?? const [])
        .map((e) => decodeTextEditEventData(e))
        .toList(growable: false),
    hostKeyPrompts: ((m['hostKeyPrompts'] as List?) ?? const [])
        .map((e) => decodeHostKeyPromptData(e))
        .toList(growable: false),
    focusedSessionId: m['focusedSessionId'] == null
        ? null
        : ((m['focusedSessionId'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeRuntimeDelta(RuntimeDelta value) => {
  'sessions': value.sessions
      .map((e) => encodeSessionInfo(e))
      .toList(growable: false),
  'sessionsChanged': value.sessionsChanged,
  'closedIds': value.closedIds.map((e) => e).toList(growable: false),
  'changedIds': value.changedIds.map((e) => e).toList(growable: false),
  'hasTransfers': value.hasTransfers,
  'commandCompletions': value.commandCompletions
      .map((e) => encodeCommandCompletion(e))
      .toList(growable: false),
  'fileOpenJobs': value.fileOpenJobs
      .map((e) => encodeFileOpenJobData(e))
      .toList(growable: false),
  'textEditEvents': value.textEditEvents
      .map((e) => encodeTextEditEventData(e))
      .toList(growable: false),
  'hostKeyPrompts': value.hostKeyPrompts
      .map((e) => encodeHostKeyPromptData(e))
      .toList(growable: false),
  'focusedSessionId': value.focusedSessionId == null
      ? null
      : (value.focusedSessionId),
};

TerminalCellData decodeTerminalCellData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalCellData(
    code: ((m['code'] as num?)?.toInt() ?? 0),
    fg: ((m['fg'] as num?)?.toInt() ?? 0),
    bg: ((m['bg'] as num?)?.toInt() ?? 0),
    flags: ((m['flags'] as num?)?.toInt() ?? 0),
    grapheme: ((m['grapheme'] as num?)?.toInt() ?? 0),
    underlineColor: ((m['underlineColor'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodeTerminalCellData(TerminalCellData value) => {
  'code': value.code,
  'fg': value.fg,
  'bg': value.bg,
  'flags': value.flags,
  'grapheme': value.grapheme,
  'underlineColor': value.underlineColor,
};

TerminalClusterData decodeTerminalClusterData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalClusterData(
    id: ((m['id'] as num?)?.toInt() ?? 0),
    text: (m['text'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeTerminalClusterData(TerminalClusterData value) => {
  'id': value.id,
  'text': value.text,
};

TerminalImageData decodeTerminalImageData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalImageData(
    id: ((m['id'] as num?)?.toInt() ?? 0),
    imageId: ((m['imageId'] as num?)?.toInt() ?? 0),
    row: ((m['row'] as num?)?.toInt() ?? 0),
    col: ((m['col'] as num?)?.toInt() ?? 0),
    cols: ((m['cols'] as num?)?.toInt() ?? 0),
    rows: ((m['rows'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodeTerminalImageData(TerminalImageData value) => {
  'id': value.id,
  'imageId': value.imageId,
  'row': value.row,
  'col': value.col,
  'cols': value.cols,
  'rows': value.rows,
};

TerminalBidiRunData decodeTerminalBidiRunData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalBidiRunData(
    startCol: ((m['startCol'] as num?)?.toInt() ?? 0),
    cols: ((m['cols'] as num?)?.toInt() ?? 0),
    visualCol: ((m['visualCol'] as num?)?.toInt() ?? 0),
    level: ((m['level'] as num?)?.toInt() ?? 0),
  );
}

Map<String, dynamic> encodeTerminalBidiRunData(TerminalBidiRunData value) => {
  'startCol': value.startCol,
  'cols': value.cols,
  'visualCol': value.visualCol,
  'level': value.level,
};

TerminalBidiRowData decodeTerminalBidiRowData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalBidiRowData(
    row: ((m['row'] as num?)?.toInt() ?? 0),
    visualToLogical: Uint32List.fromList(
      (m['visualToLogical'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(growable: false),
    ),
    logicalToVisual: Uint32List.fromList(
      (m['logicalToVisual'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(growable: false),
    ),
    runs: ((m['runs'] as List?) ?? const [])
        .map((e) => decodeTerminalBidiRunData(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodeTerminalBidiRowData(TerminalBidiRowData value) => {
  'row': value.row,
  'visualToLogical': value.visualToLogical.toList(growable: false),
  'logicalToVisual': value.logicalToVisual.toList(growable: false),
  'runs': value.runs
      .map((e) => encodeTerminalBidiRunData(e))
      .toList(growable: false),
};

ImportedThemeData decodeImportedThemeData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return ImportedThemeData(
    name: (m['name'] as String? ?? ''),
    theme: decodeThemeColors(m['theme']),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeImportedThemeData(ImportedThemeData value) => {
  'name': value.name,
  'theme': encodeThemeColors(value.theme),
  'error': value.error == null ? null : (value.error),
};

TerminalLinkData decodeTerminalLinkData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalLinkData(
    row: ((m['row'] as num?)?.toInt() ?? 0),
    col: ((m['col'] as num?)?.toInt() ?? 0),
    length: ((m['length'] as num?)?.toInt() ?? 0),
    url: (m['url'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeTerminalLinkData(TerminalLinkData value) => {
  'row': value.row,
  'col': value.col,
  'length': value.length,
  'url': value.url,
};

TerminalFrame decodeTerminalFrame(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalFrame(
    sessionId: (m['sessionId'] as String? ?? ''),
    revision: BigInt.parse('${m['revision'] ?? 0}'),
    rows: ((m['rows'] as num?)?.toInt() ?? 0),
    cols: ((m['cols'] as num?)?.toInt() ?? 0),
    cursorRow: ((m['cursorRow'] as num?)?.toInt() ?? 0),
    cursorCol: ((m['cursorCol'] as num?)?.toInt() ?? 0),
    cursorVisible: (m['cursorVisible'] as bool? ?? false),
    scrollOffset: ((m['scrollOffset'] as num?)?.toInt() ?? 0),
    maxScrollOffset: ((m['maxScrollOffset'] as num?)?.toInt() ?? 0),
    viewportStart: ((m['viewportStart'] as num?)?.toInt() ?? 0),
    alternateScreen: (m['alternateScreen'] as bool? ?? false),
    bracketedPaste: (m['bracketedPaste'] as bool? ?? false),
    mouseReporting: (m['mouseReporting'] as bool? ?? false),
    mouseReportClicks: (m['mouseReportClicks'] as bool? ?? false),
    mouseReportDrag: (m['mouseReportDrag'] as bool? ?? false),
    mouseReportMotion: (m['mouseReportMotion'] as bool? ?? false),
    mouseEncoding: ((m['mouseEncoding'] as num?)?.toInt() ?? 0),
    focusReporting: (m['focusReporting'] as bool? ?? false),
    appCursorKeys: (m['appCursorKeys'] as bool? ?? false),
    appKeypad: (m['appKeypad'] as bool? ?? false),
    modifyOtherKeys: ((m['modifyOtherKeys'] as num?)?.toInt() ?? 0),
    kittyKeyboard: ((m['kittyKeyboard'] as num?)?.toInt() ?? 0),
    cursorStyle: ((m['cursorStyle'] as num?)?.toInt() ?? 0),
    pointerShape: (m['pointerShape'] as String? ?? ''),
    notificationSeq: BigInt.parse('${m['notificationSeq'] ?? 0}'),
    notificationTitle: (m['notificationTitle'] as String? ?? ''),
    notificationBody: (m['notificationBody'] as String? ?? ''),
    title: (m['title'] as String? ?? ''),
    cwd: m['cwd'] == null ? null : ((m['cwd'] as String? ?? '')),
    bellSeq: BigInt.parse('${m['bellSeq'] ?? 0}'),
    clipboardSeq: BigInt.parse('${m['clipboardSeq'] ?? 0}'),
    clipboardText: (m['clipboardText'] as String? ?? ''),
    cursorColor: m['cursorColor'] == null
        ? null
        : (((m['cursorColor'] as num?)?.toInt() ?? 0)),
    cells: ((m['cells'] as List?) ?? const [])
        .map((e) => decodeTerminalCellData(e))
        .toList(growable: false),
    links: ((m['links'] as List?) ?? const [])
        .map((e) => decodeTerminalLinkData(e))
        .toList(growable: false),
    clusters: ((m['clusters'] as List?) ?? const [])
        .map((e) => decodeTerminalClusterData(e))
        .toList(growable: false),
    images: ((m['images'] as List?) ?? const [])
        .map((e) => decodeTerminalImageData(e))
        .toList(growable: false),
    bidiRows: ((m['bidiRows'] as List?) ?? const [])
        .map((e) => decodeTerminalBidiRowData(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodeTerminalFrame(TerminalFrame value) => {
  'sessionId': value.sessionId,
  'revision': value.revision.toString(),
  'rows': value.rows,
  'cols': value.cols,
  'cursorRow': value.cursorRow,
  'cursorCol': value.cursorCol,
  'cursorVisible': value.cursorVisible,
  'scrollOffset': value.scrollOffset,
  'maxScrollOffset': value.maxScrollOffset,
  'viewportStart': value.viewportStart,
  'alternateScreen': value.alternateScreen,
  'bracketedPaste': value.bracketedPaste,
  'mouseReporting': value.mouseReporting,
  'mouseReportClicks': value.mouseReportClicks,
  'mouseReportDrag': value.mouseReportDrag,
  'mouseReportMotion': value.mouseReportMotion,
  'mouseEncoding': value.mouseEncoding,
  'focusReporting': value.focusReporting,
  'appCursorKeys': value.appCursorKeys,
  'appKeypad': value.appKeypad,
  'modifyOtherKeys': value.modifyOtherKeys,
  'kittyKeyboard': value.kittyKeyboard,
  'cursorStyle': value.cursorStyle,
  'pointerShape': value.pointerShape,
  'notificationSeq': value.notificationSeq.toString(),
  'notificationTitle': value.notificationTitle,
  'notificationBody': value.notificationBody,
  'title': value.title,
  'cwd': value.cwd == null ? null : (value.cwd),
  'bellSeq': value.bellSeq.toString(),
  'clipboardSeq': value.clipboardSeq.toString(),
  'clipboardText': value.clipboardText,
  'cursorColor': value.cursorColor == null ? null : (value.cursorColor),
  'cells': value.cells
      .map((e) => encodeTerminalCellData(e))
      .toList(growable: false),
  'links': value.links
      .map((e) => encodeTerminalLinkData(e))
      .toList(growable: false),
  'clusters': value.clusters
      .map((e) => encodeTerminalClusterData(e))
      .toList(growable: false),
  'images': value.images
      .map((e) => encodeTerminalImageData(e))
      .toList(growable: false),
  'bidiRows': value.bidiRows
      .map((e) => encodeTerminalBidiRowData(e))
      .toList(growable: false),
};

SelectionText decodeSelectionText(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SelectionText(text: (m['text'] as String? ?? ''));
}

Map<String, dynamic> encodeSelectionText(SelectionText value) => {
  'text': value.text,
};

FileEntryData decodeFileEntryData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileEntryData(
    name: (m['name'] as String? ?? ''),
    isDir: (m['isDir'] as bool? ?? false),
    isSymlink: (m['isSymlink'] as bool? ?? false),
    size: BigInt.parse('${m['size'] ?? 0}'),
    modified: m['modified'] == null
        ? null
        : (PlatformInt64Util.from((m['modified'] as num?)?.toInt() ?? 0)),
    permissions: m['permissions'] == null
        ? null
        : ((m['permissions'] as String? ?? '')),
    owner: m['owner'] == null ? null : ((m['owner'] as String? ?? '')),
    group: m['group'] == null ? null : ((m['group'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeFileEntryData(FileEntryData value) => {
  'name': value.name,
  'isDir': value.isDir,
  'isSymlink': value.isSymlink,
  'size': value.size.toString(),
  'modified': value.modified == null
      ? null
      : (int.parse(value.modified.toString())),
  'permissions': value.permissions == null ? null : (value.permissions),
  'owner': value.owner == null ? null : (value.owner),
  'group': value.group == null ? null : (value.group),
};

DirectoryPreviewData decodeDirectoryPreviewData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return DirectoryPreviewData(
    path: (m['path'] as String? ?? ''),
    names: ((m['names'] as List?) ?? const [])
        .map((e) => (e as String? ?? ''))
        .toList(growable: false),
    total: ((m['total'] as num?)?.toInt() ?? 0),
    truncated: (m['truncated'] as bool? ?? false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeDirectoryPreviewData(DirectoryPreviewData value) => {
  'path': value.path,
  'names': value.names.map((e) => e).toList(growable: false),
  'total': value.total,
  'truncated': value.truncated,
  'error': value.error == null ? null : (value.error),
};

FileSearchResultData decodeFileSearchResultData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileSearchResultData(
    name: (m['name'] as String? ?? ''),
    relativePath: (m['relativePath'] as String? ?? ''),
    path: (m['path'] as String? ?? ''),
    parentPath: (m['parentPath'] as String? ?? ''),
    isDir: (m['isDir'] as bool? ?? false),
    size: BigInt.parse('${m['size'] ?? 0}'),
    modified: m['modified'] == null
        ? null
        : (PlatformInt64Util.from((m['modified'] as num?)?.toInt() ?? 0)),
  );
}

Map<String, dynamic> encodeFileSearchResultData(FileSearchResultData value) => {
  'name': value.name,
  'relativePath': value.relativePath,
  'path': value.path,
  'parentPath': value.parentPath,
  'isDir': value.isDir,
  'size': value.size.toString(),
  'modified': value.modified == null
      ? null
      : (int.parse(value.modified.toString())),
};

FileOpenData decodeFileOpenData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileOpenData(
    kind: (m['kind'] as String? ?? ''),
    sessionId: (m['sessionId'] as String? ?? ''),
    pane: (m['pane'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    localPath: (m['localPath'] as String? ?? ''),
    content: (m['content'] as String? ?? ''),
    size: BigInt.parse('${m['size'] ?? 0}'),
    modified: (m['modified'] as String? ?? ''),
    remote: (m['remote'] as bool? ?? false),
    openId: (m['openId'] as String? ?? ''),
    editId: (m['editId'] as String? ?? ''),
    pageCount: ((m['pageCount'] as num?)?.toInt() ?? 0),
    pageSize: ((m['pageSize'] as num?)?.toInt() ?? 0),
    pageRevision: BigInt.parse('${m['pageRevision'] ?? 0}'),
    message: m['message'] == null ? null : ((m['message'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeFileOpenData(FileOpenData value) => {
  'kind': value.kind,
  'sessionId': value.sessionId,
  'pane': value.pane,
  'name': value.name,
  'localPath': value.localPath,
  'content': value.content,
  'size': value.size.toString(),
  'modified': value.modified,
  'remote': value.remote,
  'openId': value.openId,
  'editId': value.editId,
  'pageCount': value.pageCount,
  'pageSize': value.pageSize,
  'pageRevision': value.pageRevision.toString(),
  'message': value.message == null ? null : (value.message),
};

FileOpenJobData decodeFileOpenJobData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileOpenJobData(
    jobId: (m['jobId'] as String? ?? ''),
    sessionId: (m['sessionId'] as String? ?? ''),
    pane: (m['pane'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    remote: (m['remote'] as bool? ?? false),
    stage: (m['stage'] as String? ?? ''),
    bytesDone: BigInt.parse('${m['bytesDone'] ?? 0}'),
    totalBytes: BigInt.parse('${m['totalBytes'] ?? 0}'),
    cancelRequested: (m['cancelRequested'] as bool? ?? false),
    done: (m['done'] as bool? ?? false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeFileOpenJobData(FileOpenJobData value) => {
  'jobId': value.jobId,
  'sessionId': value.sessionId,
  'pane': value.pane,
  'name': value.name,
  'remote': value.remote,
  'stage': value.stage,
  'bytesDone': value.bytesDone.toString(),
  'totalBytes': value.totalBytes.toString(),
  'cancelRequested': value.cancelRequested,
  'done': value.done,
  'error': value.error == null ? null : (value.error),
};

FileOpenStartData decodeFileOpenStartData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileOpenStartData(
    status: (m['status'] as String? ?? ''),
    jobId: (m['jobId'] as String? ?? ''),
    data: m['data'] == null ? null : (decodeFileOpenData(m['data'])),
    job: m['job'] == null ? null : (decodeFileOpenJobData(m['job'])),
    message: m['message'] == null ? null : ((m['message'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeFileOpenStartData(FileOpenStartData value) => {
  'status': value.status,
  'jobId': value.jobId,
  'data': value.data == null ? null : (encodeFileOpenData(value.data!)),
  'job': value.job == null ? null : (encodeFileOpenJobData(value.job!)),
  'message': value.message == null ? null : (value.message),
};

EditorSnapshotData decodeEditorSnapshotData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return EditorSnapshotData(
    documents: ((m['documents'] as List?) ?? const [])
        .map((e) => decodeFileOpenData(e))
        .toList(growable: false),
    jobs: ((m['jobs'] as List?) ?? const [])
        .map((e) => decodeFileOpenJobData(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodeEditorSnapshotData(EditorSnapshotData value) => {
  'documents': value.documents
      .map((e) => encodeFileOpenData(e))
      .toList(growable: false),
  'jobs': value.jobs
      .map((e) => encodeFileOpenJobData(e))
      .toList(growable: false),
};

MemoryDiagnosticsData decodeMemoryDiagnosticsData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return MemoryDiagnosticsData(
    capturedAtMs: BigInt.parse('${m['capturedAtMs'] ?? 0}'),
    processRssBytes: BigInt.parse('${m['processRssBytes'] ?? 0}'),
    rssAvailable: (m['rssAvailable'] as bool? ?? false),
    accountedBytes: BigInt.parse('${m['accountedBytes'] ?? 0}'),
    engineAccountedBytes: BigInt.parse('${m['engineAccountedBytes'] ?? 0}'),
    sessions: ((m['sessions'] as num?)?.toInt() ?? 0),
    terminalSessions: ((m['terminalSessions'] as num?)?.toInt() ?? 0),
    fileSessions: ((m['fileSessions'] as num?)?.toInt() ?? 0),
    activeConnections: ((m['activeConnections'] as num?)?.toInt() ?? 0),
    scrollbackLines: BigInt.parse('${m['scrollbackLines'] ?? 0}'),
    scrollbackBytes: BigInt.parse('${m['scrollbackBytes'] ?? 0}'),
    imageBytes: BigInt.parse('${m['imageBytes'] ?? 0}'),
    imageBudgetUsed: BigInt.parse('${m['imageBudgetUsed'] ?? 0}'),
    imageBudgetLimit: BigInt.parse('${m['imageBudgetLimit'] ?? 0}'),
    rowCacheCells: BigInt.parse('${m['rowCacheCells'] ?? 0}'),
    rowCacheBytes: BigInt.parse('${m['rowCacheBytes'] ?? 0}'),
    frameCacheCells: BigInt.parse('${m['frameCacheCells'] ?? 0}'),
    frameCacheBytes: BigInt.parse('${m['frameCacheBytes'] ?? 0}'),
    cachedFrames: ((m['cachedFrames'] as num?)?.toInt() ?? 0),
    publishedFrames: ((m['publishedFrames'] as num?)?.toInt() ?? 0),
    fileListingEntries: BigInt.parse('${m['fileListingEntries'] ?? 0}'),
    fileListingBytes: BigInt.parse('${m['fileListingBytes'] ?? 0}'),
    pathAutocompleteEntries: BigInt.parse(
      '${m['pathAutocompleteEntries'] ?? 0}',
    ),
    pathAutocompleteBytes: BigInt.parse('${m['pathAutocompleteBytes'] ?? 0}'),
    openTextDocuments: ((m['openTextDocuments'] as num?)?.toInt() ?? 0),
    textPages: ((m['textPages'] as num?)?.toInt() ?? 0),
    textContentBytes: BigInt.parse('${m['textContentBytes'] ?? 0}'),
    textSearchCacheMatches: BigInt.parse('${m['textSearchCacheMatches'] ?? 0}'),
    textSearchCacheBytes: BigInt.parse('${m['textSearchCacheBytes'] ?? 0}'),
    connectionQueueCapacity: BigInt.parse(
      '${m['connectionQueueCapacity'] ?? 0}',
    ),
    connectionQueuedEvents: BigInt.parse('${m['connectionQueuedEvents'] ?? 0}'),
    connectionQueuedBytes: BigInt.parse('${m['connectionQueuedBytes'] ?? 0}'),
    connectionPendingEvents: BigInt.parse(
      '${m['connectionPendingEvents'] ?? 0}',
    ),
    connectionPendingBytes: BigInt.parse('${m['connectionPendingBytes'] ?? 0}'),
    webCacheAvailable: (m['webCacheAvailable'] as bool? ?? false),
    webFrameCacheEntries: ((m['webFrameCacheEntries'] as num?)?.toInt() ?? 0),
    webFrameCacheBytes: BigInt.parse('${m['webFrameCacheBytes'] ?? 0}'),
    webFrameCacheLimit: BigInt.parse('${m['webFrameCacheLimit'] ?? 0}'),
    webSessionEntries: ((m['webSessionEntries'] as num?)?.toInt() ?? 0),
    webTerminalFilesEntries:
        ((m['webTerminalFilesEntries'] as num?)?.toInt() ?? 0),
    webFilesFrameEntries: ((m['webFilesFrameEntries'] as num?)?.toInt() ?? 0),
    webMonitorEntries: ((m['webMonitorEntries'] as num?)?.toInt() ?? 0),
    webClientCursors: ((m['webClientCursors'] as num?)?.toInt() ?? 0),
    webCachedTextEvents: ((m['webCachedTextEvents'] as num?)?.toInt() ?? 0),
    sessionDetails: ((m['sessionDetails'] as List?) ?? const [])
        .map((e) => decodeMemorySessionData(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodeMemoryDiagnosticsData(MemoryDiagnosticsData value) =>
    {
      'capturedAtMs': value.capturedAtMs.toString(),
      'processRssBytes': value.processRssBytes.toString(),
      'rssAvailable': value.rssAvailable,
      'accountedBytes': value.accountedBytes.toString(),
      'engineAccountedBytes': value.engineAccountedBytes.toString(),
      'sessions': value.sessions,
      'terminalSessions': value.terminalSessions,
      'fileSessions': value.fileSessions,
      'activeConnections': value.activeConnections,
      'scrollbackLines': value.scrollbackLines.toString(),
      'scrollbackBytes': value.scrollbackBytes.toString(),
      'imageBytes': value.imageBytes.toString(),
      'imageBudgetUsed': value.imageBudgetUsed.toString(),
      'imageBudgetLimit': value.imageBudgetLimit.toString(),
      'rowCacheCells': value.rowCacheCells.toString(),
      'rowCacheBytes': value.rowCacheBytes.toString(),
      'frameCacheCells': value.frameCacheCells.toString(),
      'frameCacheBytes': value.frameCacheBytes.toString(),
      'cachedFrames': value.cachedFrames,
      'publishedFrames': value.publishedFrames,
      'fileListingEntries': value.fileListingEntries.toString(),
      'fileListingBytes': value.fileListingBytes.toString(),
      'pathAutocompleteEntries': value.pathAutocompleteEntries.toString(),
      'pathAutocompleteBytes': value.pathAutocompleteBytes.toString(),
      'openTextDocuments': value.openTextDocuments,
      'textPages': value.textPages,
      'textContentBytes': value.textContentBytes.toString(),
      'textSearchCacheMatches': value.textSearchCacheMatches.toString(),
      'textSearchCacheBytes': value.textSearchCacheBytes.toString(),
      'connectionQueueCapacity': value.connectionQueueCapacity.toString(),
      'connectionQueuedEvents': value.connectionQueuedEvents.toString(),
      'connectionQueuedBytes': value.connectionQueuedBytes.toString(),
      'connectionPendingEvents': value.connectionPendingEvents.toString(),
      'connectionPendingBytes': value.connectionPendingBytes.toString(),
      'webCacheAvailable': value.webCacheAvailable,
      'webFrameCacheEntries': value.webFrameCacheEntries,
      'webFrameCacheBytes': value.webFrameCacheBytes.toString(),
      'webFrameCacheLimit': value.webFrameCacheLimit.toString(),
      'webSessionEntries': value.webSessionEntries,
      'webTerminalFilesEntries': value.webTerminalFilesEntries,
      'webFilesFrameEntries': value.webFilesFrameEntries,
      'webMonitorEntries': value.webMonitorEntries,
      'webClientCursors': value.webClientCursors,
      'webCachedTextEvents': value.webCachedTextEvents,
      'sessionDetails': value.sessionDetails
          .map((e) => encodeMemorySessionData(e))
          .toList(growable: false),
    };

MemorySessionData decodeMemorySessionData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return MemorySessionData(
    id: (m['id'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    kind: (m['kind'] as String? ?? ''),
    estimatedBytes: BigInt.parse('${m['estimatedBytes'] ?? 0}'),
    scrollbackLines: BigInt.parse('${m['scrollbackLines'] ?? 0}'),
    scrollbackBytes: BigInt.parse('${m['scrollbackBytes'] ?? 0}'),
    imageBytes: BigInt.parse('${m['imageBytes'] ?? 0}'),
    rowCacheCells: BigInt.parse('${m['rowCacheCells'] ?? 0}'),
    rowCacheBytes: BigInt.parse('${m['rowCacheBytes'] ?? 0}'),
    frameCacheCells: BigInt.parse('${m['frameCacheCells'] ?? 0}'),
    frameCacheBytes: BigInt.parse('${m['frameCacheBytes'] ?? 0}'),
    publishedFrame: (m['publishedFrame'] as bool? ?? false),
    connectionQueueCapacity: BigInt.parse(
      '${m['connectionQueueCapacity'] ?? 0}',
    ),
    connectionQueueEvents: BigInt.parse('${m['connectionQueueEvents'] ?? 0}'),
    connectionQueueBytes: BigInt.parse('${m['connectionQueueBytes'] ?? 0}'),
    connectionPendingEvents: BigInt.parse(
      '${m['connectionPendingEvents'] ?? 0}',
    ),
    connectionPendingBytes: BigInt.parse('${m['connectionPendingBytes'] ?? 0}'),
    fileListingEntries: BigInt.parse('${m['fileListingEntries'] ?? 0}'),
    fileListingBytes: BigInt.parse('${m['fileListingBytes'] ?? 0}'),
    pathAutocompleteEntries: BigInt.parse(
      '${m['pathAutocompleteEntries'] ?? 0}',
    ),
    pathAutocompleteBytes: BigInt.parse('${m['pathAutocompleteBytes'] ?? 0}'),
    openTextDocuments: ((m['openTextDocuments'] as num?)?.toInt() ?? 0),
    textPages: ((m['textPages'] as num?)?.toInt() ?? 0),
    textContentBytes: BigInt.parse('${m['textContentBytes'] ?? 0}'),
    textSearchCacheMatches: BigInt.parse('${m['textSearchCacheMatches'] ?? 0}'),
    textSearchCacheBytes: BigInt.parse('${m['textSearchCacheBytes'] ?? 0}'),
  );
}

Map<String, dynamic> encodeMemorySessionData(MemorySessionData value) => {
  'id': value.id,
  'name': value.name,
  'kind': value.kind,
  'estimatedBytes': value.estimatedBytes.toString(),
  'scrollbackLines': value.scrollbackLines.toString(),
  'scrollbackBytes': value.scrollbackBytes.toString(),
  'imageBytes': value.imageBytes.toString(),
  'rowCacheCells': value.rowCacheCells.toString(),
  'rowCacheBytes': value.rowCacheBytes.toString(),
  'frameCacheCells': value.frameCacheCells.toString(),
  'frameCacheBytes': value.frameCacheBytes.toString(),
  'publishedFrame': value.publishedFrame,
  'connectionQueueCapacity': value.connectionQueueCapacity.toString(),
  'connectionQueueEvents': value.connectionQueueEvents.toString(),
  'connectionQueueBytes': value.connectionQueueBytes.toString(),
  'connectionPendingEvents': value.connectionPendingEvents.toString(),
  'connectionPendingBytes': value.connectionPendingBytes.toString(),
  'fileListingEntries': value.fileListingEntries.toString(),
  'fileListingBytes': value.fileListingBytes.toString(),
  'pathAutocompleteEntries': value.pathAutocompleteEntries.toString(),
  'pathAutocompleteBytes': value.pathAutocompleteBytes.toString(),
  'openTextDocuments': value.openTextDocuments,
  'textPages': value.textPages,
  'textContentBytes': value.textContentBytes.toString(),
  'textSearchCacheMatches': value.textSearchCacheMatches.toString(),
  'textSearchCacheBytes': value.textSearchCacheBytes.toString(),
};

TextEditEventData decodeTextEditEventData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextEditEventData(
    sessionId: (m['sessionId'] as String? ?? ''),
    editId: (m['editId'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    kind: (m['kind'] as String? ?? ''),
    message: m['message'] == null ? null : ((m['message'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeTextEditEventData(TextEditEventData value) => {
  'sessionId': value.sessionId,
  'editId': value.editId,
  'name': value.name,
  'kind': value.kind,
  'message': value.message == null ? null : (value.message),
};

TextEditOperationData decodeTextEditOperationData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextEditOperationData(
    start: ((m['start'] as num?)?.toInt() ?? 0),
    end: ((m['end'] as num?)?.toInt() ?? 0),
    replacement: (m['replacement'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeTextEditOperationData(TextEditOperationData value) =>
    {'start': value.start, 'end': value.end, 'replacement': value.replacement};

TextEditApplyResultData decodeTextEditApplyResultData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextEditApplyResultData(
    ok: (m['ok'] as bool? ?? false),
    revision: BigInt.parse('${m['revision'] ?? 0}'),
    lineCount: ((m['lineCount'] as num?)?.toInt() ?? 0),
    newlines: ((m['newlines'] as num?)?.toInt() ?? 0),
    maxColumns: ((m['maxColumns'] as num?)?.toInt() ?? 0),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeTextEditApplyResultData(
  TextEditApplyResultData value,
) => {
  'ok': value.ok,
  'revision': value.revision.toString(),
  'lineCount': value.lineCount,
  'newlines': value.newlines,
  'maxColumns': value.maxColumns,
  'error': value.error == null ? null : (value.error),
};

TextPageData decodeTextPageData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextPageData(
    index: ((m['index'] as num?)?.toInt() ?? 0),
    pageCount: ((m['pageCount'] as num?)?.toInt() ?? 0),
    content: (m['content'] as String? ?? ''),
    revision: BigInt.parse('${m['revision'] ?? 0}'),
    size: BigInt.parse('${m['size'] ?? 0}'),
    modified: (m['modified'] as String? ?? ''),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeTextPageData(TextPageData value) => {
  'index': value.index,
  'pageCount': value.pageCount,
  'content': value.content,
  'revision': value.revision.toString(),
  'size': value.size.toString(),
  'modified': value.modified,
  'error': value.error == null ? null : (value.error),
};

TextHighlightSpanData decodeTextHighlightSpanData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextHighlightSpanData(
    start: ((m['start'] as num?)?.toInt() ?? 0),
    end: ((m['end'] as num?)?.toInt() ?? 0),
    kind: (m['kind'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeTextHighlightSpanData(TextHighlightSpanData value) =>
    {'start': value.start, 'end': value.end, 'kind': value.kind};

TextHighlightData decodeTextHighlightData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextHighlightData(
    pageIndex: ((m['pageIndex'] as num?)?.toInt() ?? 0),
    revision: BigInt.parse('${m['revision'] ?? 0}'),
    spans: ((m['spans'] as List?) ?? const [])
        .map((e) => decodeTextHighlightSpanData(e))
        .toList(growable: false),
    complete: (m['complete'] as bool? ?? false),
    truncated: (m['truncated'] as bool? ?? false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeTextHighlightData(TextHighlightData value) => {
  'pageIndex': value.pageIndex,
  'revision': value.revision.toString(),
  'spans': value.spans
      .map((e) => encodeTextHighlightSpanData(e))
      .toList(growable: false),
  'complete': value.complete,
  'truncated': value.truncated,
  'error': value.error == null ? null : (value.error),
};

TextSearchMatchData decodeTextSearchMatchData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextSearchMatchData(
    pageIndex: ((m['pageIndex'] as num?)?.toInt() ?? 0),
    offset: ((m['offset'] as num?)?.toInt() ?? 0),
    length: ((m['length'] as num?)?.toInt() ?? 0),
    preview: (m['preview'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeTextSearchMatchData(TextSearchMatchData value) => {
  'pageIndex': value.pageIndex,
  'offset': value.offset,
  'length': value.length,
  'preview': value.preview,
};

TextSearchResultData decodeTextSearchResultData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TextSearchResultData(
    matches: ((m['matches'] as List?) ?? const [])
        .map((e) => decodeTextSearchMatchData(e))
        .toList(growable: false),
    total: ((m['total'] as num?)?.toInt() ?? 0),
    offset: ((m['offset'] as num?)?.toInt() ?? 0),
    limit: ((m['limit'] as num?)?.toInt() ?? 0),
    truncated: (m['truncated'] as bool? ?? false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeTextSearchResultData(TextSearchResultData value) => {
  'matches': value.matches
      .map((e) => encodeTextSearchMatchData(e))
      .toList(growable: false),
  'total': value.total,
  'offset': value.offset,
  'limit': value.limit,
  'truncated': value.truncated,
  'error': value.error == null ? null : (value.error),
};

FileSaveResultData decodeFileSaveResultData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileSaveResultData(
    ok: (m['ok'] as bool? ?? false),
    conflict: (m['conflict'] as bool? ?? false),
    message: m['message'] == null ? null : ((m['message'] as String? ?? '')),
    size: BigInt.parse('${m['size'] ?? 0}'),
    modified: (m['modified'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeFileSaveResultData(FileSaveResultData value) => {
  'ok': value.ok,
  'conflict': value.conflict,
  'message': value.message == null ? null : (value.message),
  'size': value.size.toString(),
  'modified': value.modified,
};

ExternalOpenData decodeExternalOpenData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return ExternalOpenData(
    id: (m['id'] as String? ?? ''),
    pane: (m['pane'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    localPath: (m['localPath'] as String? ?? ''),
    remote: (m['remote'] as bool? ?? false),
    modified: (m['modified'] as bool? ?? false),
    signature: (m['signature'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeExternalOpenData(ExternalOpenData value) => {
  'id': value.id,
  'pane': value.pane,
  'name': value.name,
  'localPath': value.localPath,
  'remote': value.remote,
  'modified': value.modified,
  'signature': value.signature,
};

FileDragData decodeFileDragData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileDragData(
    paths: ((m['paths'] as List?) ?? const [])
        .map((e) => (e as String? ?? ''))
        .toList(growable: false),
    tempDir: m['tempDir'] == null ? null : ((m['tempDir'] as String? ?? '')),
    shellIdList: m['shellIdList'] == null
        ? null
        : (Uint8List.fromList(
            (m['shellIdList'] as List? ?? const [])
                .map((e) => (e as num).toInt())
                .toList(growable: false),
          )),
    virtualFiles: ((m['virtualFiles'] as List?) ?? const [])
        .map((e) => decodeFileDragStreamData(e))
        .toList(growable: false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeFileDragData(FileDragData value) => {
  'paths': value.paths.map((e) => e).toList(growable: false),
  'tempDir': value.tempDir == null ? null : (value.tempDir),
  'shellIdList': value.shellIdList == null
      ? null
      : (value.shellIdList!.toList(growable: false)),
  'virtualFiles': value.virtualFiles
      .map((e) => encodeFileDragStreamData(e))
      .toList(growable: false),
  'error': value.error == null ? null : (value.error),
};

FileDragStreamData decodeFileDragStreamData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileDragStreamData(
    streamId: (m['streamId'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    size: BigInt.parse('${m['size'] ?? 0}'),
  );
}

Map<String, dynamic> encodeFileDragStreamData(FileDragStreamData value) => {
  'streamId': value.streamId,
  'name': value.name,
  'size': value.size.toString(),
};

FileDragChunkData decodeFileDragChunkData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileDragChunkData(
    data: Uint8List.fromList(
      (m['data'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(growable: false),
    ),
    done: (m['done'] as bool? ?? false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeFileDragChunkData(FileDragChunkData value) => {
  'data': value.data.toList(growable: false),
  'done': value.done,
  'error': value.error == null ? null : (value.error),
};

FilePaneData decodeFilePaneData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FilePaneData(
    pane: (m['pane'] as String? ?? ''),
    cwd: (m['cwd'] as String? ?? ''),
    entries: ((m['entries'] as List?) ?? const [])
        .map((e) => decodeFileEntryData(e))
        .toList(growable: false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
    loading: (m['loading'] as bool? ?? false),
    sortKey: (m['sortKey'] as String? ?? ''),
    sortAsc: (m['sortAsc'] as bool? ?? false),
    filter: (m['filter'] as String? ?? ''),
    showHidden: (m['showHidden'] as bool? ?? false),
    exists: (m['exists'] as bool? ?? false),
    storageTotal: BigInt.parse('${m['storageTotal'] ?? 0}'),
    storageAvail: BigInt.parse('${m['storageAvail'] ?? 0}'),
  );
}

Map<String, dynamic> encodeFilePaneData(FilePaneData value) => {
  'pane': value.pane,
  'cwd': value.cwd,
  'entries': value.entries
      .map((e) => encodeFileEntryData(e))
      .toList(growable: false),
  'error': value.error == null ? null : (value.error),
  'loading': value.loading,
  'sortKey': value.sortKey,
  'sortAsc': value.sortAsc,
  'filter': value.filter,
  'showHidden': value.showHidden,
  'exists': value.exists,
  'storageTotal': value.storageTotal.toString(),
  'storageAvail': value.storageAvail.toString(),
};

TransferTaskData decodeTransferTaskData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TransferTaskData(
    id: BigInt.parse('${m['id'] ?? 0}'),
    label: (m['label'] as String? ?? ''),
    state: (m['state'] as String? ?? ''),
    progress: ((m['progress'] as num?)?.toDouble() ?? 0.0),
    message: m['message'] == null ? null : ((m['message'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeTransferTaskData(TransferTaskData value) => {
  'id': value.id.toString(),
  'label': value.label,
  'state': value.state,
  'progress': value.progress,
  'message': value.message == null ? null : (value.message),
};

TransferFileData decodeTransferFileData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TransferFileData(
    name: (m['name'] as String? ?? ''),
    state: (m['state'] as String? ?? ''),
    progress: ((m['progress'] as num?)?.toDouble() ?? 0.0),
    bytesDone: BigInt.parse('${m['bytesDone'] ?? 0}'),
    totalBytes: BigInt.parse('${m['totalBytes'] ?? 0}'),
  );
}

Map<String, dynamic> encodeTransferFileData(TransferFileData value) => {
  'name': value.name,
  'state': value.state,
  'progress': value.progress,
  'bytesDone': value.bytesDone.toString(),
  'totalBytes': value.totalBytes.toString(),
};

TransferData decodeTransferData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TransferData(
    active: (m['active'] as bool? ?? false),
    progress: ((m['progress'] as num?)?.toDouble() ?? 0.0),
    label: (m['label'] as String? ?? ''),
    statusMessage: m['statusMessage'] == null
        ? null
        : ((m['statusMessage'] as String? ?? '')),
    failed: (m['failed'] as bool? ?? false),
    cancelled: (m['cancelled'] as bool? ?? false),
    queued: ((m['queued'] as num?)?.toInt() ?? 0),
    pendingFiles: ((m['pendingFiles'] as num?)?.toInt() ?? 0),
    files: ((m['files'] as List?) ?? const [])
        .map((e) => decodeTransferFileData(e))
        .toList(growable: false),
    tasks: ((m['tasks'] as List?) ?? const [])
        .map((e) => decodeTransferTaskData(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodeTransferData(TransferData value) => {
  'active': value.active,
  'progress': value.progress,
  'label': value.label,
  'statusMessage': value.statusMessage == null ? null : (value.statusMessage),
  'failed': value.failed,
  'cancelled': value.cancelled,
  'queued': value.queued,
  'pendingFiles': value.pendingFiles,
  'files': value.files
      .map((e) => encodeTransferFileData(e))
      .toList(growable: false),
  'tasks': value.tasks
      .map((e) => encodeTransferTaskData(e))
      .toList(growable: false),
};

FileManagerFrame decodeFileManagerFrame(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return FileManagerFrame(
    sessionId: (m['sessionId'] as String? ?? ''),
    title: (m['title'] as String? ?? ''),
    mode: (m['mode'] as String? ?? ''),
    panes: ((m['panes'] as List?) ?? const [])
        .map((e) => decodeFilePaneData(e))
        .toList(growable: false),
    activePane: (m['activePane'] as String? ?? ''),
    clipboardCount: ((m['clipboardCount'] as num?)?.toInt() ?? 0),
    clipboardCut: (m['clipboardCut'] as bool? ?? false),
    clipboardFromRemote: (m['clipboardFromRemote'] as bool? ?? false),
    status: m['status'] == null ? null : ((m['status'] as String? ?? '')),
    transfer: decodeTransferData(m['transfer']),
  );
}

Map<String, dynamic> encodeFileManagerFrame(FileManagerFrame value) => {
  'sessionId': value.sessionId,
  'title': value.title,
  'mode': value.mode,
  'panes': value.panes
      .map((e) => encodeFilePaneData(e))
      .toList(growable: false),
  'activePane': value.activePane,
  'clipboardCount': value.clipboardCount,
  'clipboardCut': value.clipboardCut,
  'clipboardFromRemote': value.clipboardFromRemote,
  'status': value.status == null ? null : (value.status),
  'transfer': encodeTransferData(value.transfer),
};

SessionFilesData decodeSessionFilesData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SessionFilesData(
    cwd: m['cwd'] == null ? null : ((m['cwd'] as String? ?? '')),
    entries: ((m['entries'] as List?) ?? const [])
        .map((e) => decodeFileEntryData(e))
        .toList(growable: false),
    error: m['error'] == null ? null : ((m['error'] as String? ?? '')),
    loading: (m['loading'] as bool? ?? false),
    waitingCwd: (m['waitingCwd'] as bool? ?? false),
    storageTotal: BigInt.parse('${m['storageTotal'] ?? 0}'),
    storageAvail: BigInt.parse('${m['storageAvail'] ?? 0}'),
  );
}

Map<String, dynamic> encodeSessionFilesData(SessionFilesData value) => {
  'cwd': value.cwd == null ? null : (value.cwd),
  'entries': value.entries
      .map((e) => encodeFileEntryData(e))
      .toList(growable: false),
  'error': value.error == null ? null : (value.error),
  'loading': value.loading,
  'waitingCwd': value.waitingCwd,
  'storageTotal': value.storageTotal.toString(),
  'storageAvail': value.storageAvail.toString(),
};

EntryInfoData decodeEntryInfoData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return EntryInfoData(
    path: (m['path'] as String? ?? ''),
    name: (m['name'] as String? ?? ''),
    kind: (m['kind'] as String? ?? ''),
    size: BigInt.parse('${m['size'] ?? 0}'),
    permissions: (m['permissions'] as String? ?? ''),
    owner: (m['owner'] as String? ?? ''),
    group: (m['group'] as String? ?? ''),
    mode: m['mode'] == null ? null : (((m['mode'] as num?)?.toInt() ?? 0)),
    canChmod: (m['canChmod'] as bool? ?? false),
    canChown: (m['canChown'] as bool? ?? false),
    modified: (m['modified'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeEntryInfoData(EntryInfoData value) => {
  'path': value.path,
  'name': value.name,
  'kind': value.kind,
  'size': value.size.toString(),
  'permissions': value.permissions,
  'owner': value.owner,
  'group': value.group,
  'mode': value.mode == null ? null : (value.mode),
  'canChmod': value.canChmod,
  'canChown': value.canChown,
  'modified': value.modified,
};

MetricsPoint decodeMetricsPoint(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return MetricsPoint(
    tsMs: BigInt.parse('${m['tsMs'] ?? 0}'),
    load1: ((m['load1'] as num?)?.toDouble() ?? 0.0),
    memUsedRatio: ((m['memUsedRatio'] as num?)?.toDouble() ?? 0.0),
    diskUsedRatio: ((m['diskUsedRatio'] as num?)?.toDouble() ?? 0.0),
    netRxBps: ((m['netRxBps'] as num?)?.toDouble() ?? 0.0),
    netTxBps: ((m['netTxBps'] as num?)?.toDouble() ?? 0.0),
  );
}

Map<String, dynamic> encodeMetricsPoint(MetricsPoint value) => {
  'tsMs': value.tsMs.toString(),
  'load1': value.load1,
  'memUsedRatio': value.memUsedRatio,
  'diskUsedRatio': value.diskUsedRatio,
  'netRxBps': value.netRxBps,
  'netTxBps': value.netTxBps,
};

DiskStatusData decodeDiskStatusData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return DiskStatusData(
    mount: (m['mount'] as String? ?? ''),
    total: BigInt.parse('${m['total'] ?? 0}'),
    avail: BigInt.parse('${m['avail'] ?? 0}'),
  );
}

Map<String, dynamic> encodeDiskStatusData(DiskStatusData value) => {
  'mount': value.mount,
  'total': value.total.toString(),
  'avail': value.avail.toString(),
};

RemoteStatusData decodeRemoteStatusData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return RemoteStatusData(
    hostname: m['hostname'] == null ? null : ((m['hostname'] as String? ?? '')),
    cwd: m['cwd'] == null ? null : ((m['cwd'] as String? ?? '')),
    cpuLoad1: ((m['cpuLoad1'] as num?)?.toDouble() ?? 0.0),
    cpuLoad5: ((m['cpuLoad5'] as num?)?.toDouble() ?? 0.0),
    cpuLoad15: ((m['cpuLoad15'] as num?)?.toDouble() ?? 0.0),
    cpuUsagePercent: m['cpuUsagePercent'] == null
        ? null
        : (((m['cpuUsagePercent'] as num?)?.toDouble() ?? 0.0)),
    memTotal: BigInt.parse('${m['memTotal'] ?? 0}'),
    memUsed: BigInt.parse('${m['memUsed'] ?? 0}'),
    memAvail: BigInt.parse('${m['memAvail'] ?? 0}'),
    diskMount: m['diskMount'] == null
        ? null
        : ((m['diskMount'] as String? ?? '')),
    diskTotal: BigInt.parse('${m['diskTotal'] ?? 0}'),
    diskAvail: BigInt.parse('${m['diskAvail'] ?? 0}'),
    disks: ((m['disks'] as List?) ?? const [])
        .map((e) => decodeDiskStatusData(e))
        .toList(growable: false),
    netRxBps: BigInt.parse('${m['netRxBps'] ?? 0}'),
    netTxBps: BigInt.parse('${m['netTxBps'] ?? 0}'),
    uptimeSecs: m['uptimeSecs'] == null
        ? null
        : (BigInt.parse('${m['uptimeSecs'] ?? 0}')),
  );
}

Map<String, dynamic> encodeRemoteStatusData(RemoteStatusData value) => {
  'hostname': value.hostname == null ? null : (value.hostname),
  'cwd': value.cwd == null ? null : (value.cwd),
  'cpuLoad1': value.cpuLoad1,
  'cpuLoad5': value.cpuLoad5,
  'cpuLoad15': value.cpuLoad15,
  'cpuUsagePercent': value.cpuUsagePercent == null
      ? null
      : (value.cpuUsagePercent),
  'memTotal': value.memTotal.toString(),
  'memUsed': value.memUsed.toString(),
  'memAvail': value.memAvail.toString(),
  'diskMount': value.diskMount == null ? null : (value.diskMount),
  'diskTotal': value.diskTotal.toString(),
  'diskAvail': value.diskAvail.toString(),
  'disks': value.disks
      .map((e) => encodeDiskStatusData(e))
      .toList(growable: false),
  'netRxBps': value.netRxBps.toString(),
  'netTxBps': value.netTxBps.toString(),
  'uptimeSecs': value.uptimeSecs == null ? null : (value.uptimeSecs.toString()),
};

MonitorData decodeMonitorData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return MonitorData(
    available: (m['available'] as bool? ?? false),
    status: m['status'] == null ? null : (decodeRemoteStatusData(m['status'])),
    history: ((m['history'] as List?) ?? const [])
        .map((e) => decodeMetricsPoint(e))
        .toList(growable: false),
  );
}

Map<String, dynamic> encodeMonitorData(MonitorData value) => {
  'available': value.available,
  'status': value.status == null
      ? null
      : (encodeRemoteStatusData(value.status!)),
  'history': value.history
      .map((e) => encodeMetricsPoint(e))
      .toList(growable: false),
};

SerialPortData decodeSerialPortData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return SerialPortData(
    name: (m['name'] as String? ?? ''),
    label: (m['label'] as String? ?? ''),
  );
}

Map<String, dynamic> encodeSerialPortData(SerialPortData value) => {
  'name': value.name,
  'label': value.label,
};

OpResult decodeOpResult(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return OpResult(
    ok: (m['ok'] as bool? ?? false),
    message: m['message'] == null ? null : ((m['message'] as String? ?? '')),
    id: m['id'] == null ? null : ((m['id'] as String? ?? '')),
  );
}

Map<String, dynamic> encodeOpResult(OpResult value) => {
  'ok': value.ok,
  'message': value.message == null ? null : (value.message),
  'id': value.id == null ? null : (value.id),
};
