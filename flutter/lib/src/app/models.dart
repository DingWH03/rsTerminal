import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;

import '../rust/api/types.dart';
import 'l10n.dart';

class _Unset {
  const _Unset();
}

const Object _unset = _Unset();

T? _nullableField<T>(Object? value, T? current) =>
    identical(value, _unset) ? current : value as T?;

extension SessionInfoX on SessionInfo {
  /// Stable first-line session name. Files sessions opened without a saved
  /// connection are the built-in local file manager and follow UI language.
  String displayName(L10n l10n) {
    if (kind == 'files' && savedConnectionId == null) {
      return l10n.t('home_file_manager');
    }
    final stable = name.trim();
    if (stable.isNotEmpty) return stable;
    final fallback = label.trim();
    return fallback;
  }

  /// Stable identity with the configured remote SSH host/IP shown once,
  /// e.g. `Prod(1.2.3.4)` (from connection config, not OS hostname).
  /// Unnamed sessions already look like `user@host`, so they stay unchanged.
  String displayIdentity(L10n l10n) {
    final base = displayName(l10n);
    final remoteHost = host?.trim() ?? '';
    if (remoteHost.isEmpty) return base;
    if (base.isEmpty) return remoteHost;
    final lowerBase = base.toLowerCase();
    final lowerHost = remoteHost.toLowerCase();
    if (lowerBase == lowerHost ||
        lowerBase.endsWith('@$lowerHost') ||
        lowerBase.endsWith(' $lowerHost') ||
        lowerBase.endsWith(':$lowerHost') ||
        lowerBase.endsWith('($lowerHost)')) {
      return base;
    }
    return '$base($remoteHost)';
  }

  /// Stable numbered identity (number is assigned by the Rust engine and
  /// never changes while the session stays open).
  String displayNumberedIdentity(L10n l10n) {
    final identity = displayIdentity(l10n);
    return number > 0 ? '$number. $identity' : identity;
  }

  /// Backward-compatible helper used by older call sites/tests.
  String displayLabel(L10n l10n) => displayName(l10n);

  /// Secondary line when connected: active command/title while busy, otherwise
  /// the working path, with connection type as a final fallback.
  String sessionSubtitle() {
    final active = activity?.trim();
    if (active != null && active.isNotEmpty) return active;
    final path = cwd?.trim();
    if (path != null && path.isNotEmpty) return path;
    return connType;
  }
}

extension ConnectionDataX on ConnectionData {
  /// Connection title with a backend-compatible fallback when the optional
  /// name is left empty (`username@host` for SSH, device/port otherwise).
  String displayName(L10n l10n, List<UserData> users) {
    final explicit = name.trim();
    if (explicit.isNotEmpty) return explicit;
    switch (connType) {
      case 'ssh':
        String? authUsername;
        final authId = authUserId;
        if (authId != null) {
          for (final user in users) {
            if (user.id == authId) {
              final username = user.username.trim();
              if (username.isNotEmpty) authUsername = username;
              break;
            }
          }
        }
        final legacy = sshUser?.trim();
        final username =
            authUsername ??
            (legacy != null && legacy.isNotEmpty ? legacy : 'root');
        final host = sshHost?.trim();
        return '$username@${host != null && host.isNotEmpty ? host : '?'}';
      case 'serial':
        final port = serialPort?.trim();
        return port != null && port.isNotEmpty ? port : l10n.t('filter_serial');
      case 'ble':
        final device = bleDevice?.trim();
        return device != null && device.isNotEmpty
            ? device
            : l10n.t('filter_ble');
      default:
        return l10n.t('home_local_terminal');
    }
  }

  ConnectionData copyWith({
    String? id,
    String? name,
    String? connType,
    bool? favorite,
    Object? lastConnected = _unset,
    Object? shell = _unset,
    Object? workingDir = _unset,
    Object? sshHost = _unset,
    Object? sshPort = _unset,
    Object? sshUser = _unset,
    Object? proxyJump = _unset,
    List<PortForwardData>? portForwards,
    Object? sshPassword = _unset,
    bool? hasSshPassword,
    Object? authUserId = _unset,
    Object? profileId = _unset,
    List<EnvVarData>? envVars,
    Object? serialPort = _unset,
    Object? serialBaud = _unset,
    Object? bleDevice = _unset,
  }) {
    return ConnectionData(
      id: id ?? this.id,
      name: name ?? this.name,
      connType: connType ?? this.connType,
      favorite: favorite ?? this.favorite,
      lastConnected: _nullableField<String>(lastConnected, this.lastConnected),
      shell: _nullableField<String>(shell, this.shell),
      workingDir: _nullableField<String>(workingDir, this.workingDir),
      sshHost: _nullableField<String>(sshHost, this.sshHost),
      sshPort: _nullableField<int>(sshPort, this.sshPort),
      sshUser: _nullableField<String>(sshUser, this.sshUser),
      proxyJump: _nullableField<String>(proxyJump, this.proxyJump),
      portForwards: portForwards ?? this.portForwards,
      sshPassword: _nullableField<String>(sshPassword, this.sshPassword),
      hasSshPassword: hasSshPassword ?? this.hasSshPassword,
      authUserId: _nullableField<String>(authUserId, this.authUserId),
      profileId: _nullableField<String>(profileId, this.profileId),
      envVars: envVars ?? this.envVars,
      serialPort: _nullableField<String>(serialPort, this.serialPort),
      serialBaud: _nullableField<int>(serialBaud, this.serialBaud),
      bleDevice: _nullableField<String>(bleDevice, this.bleDevice),
    );
  }
}

extension ProfileDataX on ProfileData {
  ProfileData copyWith({
    String? id,
    String? name,
    String? description,
    String? terminalFont,
    double? fontSize,
    double? lineSpacing,
    double? cellWidthScale,
    ThemeColors? theme,
    String? cursorStyle,
    bool? boldIsBright,
    int? scrollbackLines,
    String? terminalType,
    String? bell,
    bool? enableBracketedPaste,
    bool? enableSgrMouse,
    bool? autoWrap,
    String? wordSeparators,
    String? keyboardMode,
    bool? isDefault,
  }) {
    return ProfileData(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      terminalFont: terminalFont ?? this.terminalFont,
      fontSize: fontSize ?? this.fontSize,
      lineSpacing: lineSpacing ?? this.lineSpacing,
      cellWidthScale: cellWidthScale ?? this.cellWidthScale,
      theme: theme ?? this.theme,
      cursorStyle: cursorStyle ?? this.cursorStyle,
      boldIsBright: boldIsBright ?? this.boldIsBright,
      scrollbackLines: scrollbackLines ?? this.scrollbackLines,
      terminalType: terminalType ?? this.terminalType,
      bell: bell ?? this.bell,
      enableBracketedPaste: enableBracketedPaste ?? this.enableBracketedPaste,
      enableSgrMouse: enableSgrMouse ?? this.enableSgrMouse,
      autoWrap: autoWrap ?? this.autoWrap,
      wordSeparators: wordSeparators ?? this.wordSeparators,
      keyboardMode: keyboardMode ?? this.keyboardMode,
      isDefault: isDefault ?? this.isDefault,
    );
  }
}

extension ThemeColorsX on ThemeColors {
  ThemeColors copyWith({
    int? bg,
    int? fg,
    int? cursor,
    int? selection,
    int? scrollbarThumb,
    int? scrollbarThumbHover,
    int? black,
    int? red,
    int? green,
    int? yellow,
    int? blue,
    int? magenta,
    int? cyan,
    int? white,
    int? brightBlack,
    int? brightRed,
    int? brightGreen,
    int? brightYellow,
    int? brightBlue,
    int? brightMagenta,
    int? brightCyan,
    int? brightWhite,
  }) {
    return ThemeColors(
      bg: bg ?? this.bg,
      fg: fg ?? this.fg,
      cursor: cursor ?? this.cursor,
      selection: selection ?? this.selection,
      scrollbarThumb: scrollbarThumb ?? this.scrollbarThumb,
      scrollbarThumbHover: scrollbarThumbHover ?? this.scrollbarThumbHover,
      black: black ?? this.black,
      red: red ?? this.red,
      green: green ?? this.green,
      yellow: yellow ?? this.yellow,
      blue: blue ?? this.blue,
      magenta: magenta ?? this.magenta,
      cyan: cyan ?? this.cyan,
      white: white ?? this.white,
      brightBlack: brightBlack ?? this.brightBlack,
      brightRed: brightRed ?? this.brightRed,
      brightGreen: brightGreen ?? this.brightGreen,
      brightYellow: brightYellow ?? this.brightYellow,
      brightBlue: brightBlue ?? this.brightBlue,
      brightMagenta: brightMagenta ?? this.brightMagenta,
      brightCyan: brightCyan ?? this.brightCyan,
      brightWhite: brightWhite ?? this.brightWhite,
    );
  }
}

extension UserDataX on UserData {
  UserData copyWith({
    String? id,
    String? name,
    String? username,
    Object? password = _unset,
    bool? hasPassword,
    Object? sshKeyId = _unset,
  }) {
    return UserData(
      id: id ?? this.id,
      name: name ?? this.name,
      username: username ?? this.username,
      password: _nullableField<String>(password, this.password),
      hasPassword: hasPassword ?? this.hasPassword,
      sshKeyId: _nullableField<String>(sshKeyId, this.sshKeyId),
    );
  }
}

extension CommandDataX on CommandData {
  CommandData copyWith({
    String? id,
    String? name,
    String? command,
    bool? autoExecute,
    PlatformInt64? sortOrder,
  }) {
    return CommandData(
      id: id ?? this.id,
      name: name ?? this.name,
      command: command ?? this.command,
      autoExecute: autoExecute ?? this.autoExecute,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

extension PrefsDataX on PrefsData {
  PrefsData copyWith({
    String? language,
    String? uiTheme,
    String? inputMode,
    bool? monitorRemoteFiles,
    bool? checkUpdates,
    bool? updateCheckPrompted,
    String? textOpenMode,
    double? editorFontSize,
    bool? editorShowSearch,
    bool? editorWordWrap,
    double? editorSearchWidth,
    String? fileViewMode,
    String? filePaneLayout,
    bool? fileShowHidden,
    bool? terminalStatusBar,
    bool? terminalAutoHighlight,
    bool? terminalConfirmCopy,
    bool? terminalConfirmPaste,
    String? fileDragMode,
    Uint32List? paneAccentColors,
    double? functionPaneWidth,
    String? configDir,
    List<ShortcutData>? shortcuts,
  }) {
    return PrefsData(
      language: language ?? this.language,
      uiTheme: uiTheme ?? this.uiTheme,
      inputMode: inputMode ?? this.inputMode,
      monitorRemoteFiles: monitorRemoteFiles ?? this.monitorRemoteFiles,
      checkUpdates: checkUpdates ?? this.checkUpdates,
      updateCheckPrompted: updateCheckPrompted ?? this.updateCheckPrompted,
      textOpenMode: textOpenMode ?? this.textOpenMode,
      editorFontSize: editorFontSize ?? this.editorFontSize,
      editorShowSearch: editorShowSearch ?? this.editorShowSearch,
      editorWordWrap: editorWordWrap ?? this.editorWordWrap,
      editorSearchWidth: editorSearchWidth ?? this.editorSearchWidth,
      fileViewMode: fileViewMode ?? this.fileViewMode,
      filePaneLayout: filePaneLayout ?? this.filePaneLayout,
      fileShowHidden: fileShowHidden ?? this.fileShowHidden,
      terminalStatusBar: terminalStatusBar ?? this.terminalStatusBar,
      terminalAutoHighlight:
          terminalAutoHighlight ?? this.terminalAutoHighlight,
      terminalConfirmCopy: terminalConfirmCopy ?? this.terminalConfirmCopy,
      terminalConfirmPaste: terminalConfirmPaste ?? this.terminalConfirmPaste,
      fileDragMode: fileDragMode ?? this.fileDragMode,
      paneAccentColors: paneAccentColors ?? this.paneAccentColors,
      functionPaneWidth: functionPaneWidth ?? this.functionPaneWidth,
      configDir: configDir ?? this.configDir,
      shortcuts: shortcuts ?? this.shortcuts,
    );
  }
}

ConnectionData newConnection(String type) {
  return ConnectionData(
    id: '',
    name: '',
    connType: type,
    favorite: false,
    lastConnected: null,
    shell: null,
    workingDir: null,
    sshHost: null,
    sshPort: 22,
    sshUser: null,
    proxyJump: null,
    portForwards: const [],
    sshPassword: null,
    hasSshPassword: false,
    authUserId: null,
    profileId: null,
    envVars: const [],
    serialPort: null,
    serialBaud: 115200,
    bleDevice: null,
  );
}

UserData newUser() => const UserData(
  id: '',
  name: '',
  username: '',
  password: null,
  hasPassword: false,
  sshKeyId: null,
);

CommandData newCommand() => CommandData(
  id: '',
  name: '',
  command: '',
  autoExecute: false,
  sortOrder: PlatformInt64Util.from(0),
);

ProfileData newProfile() {
  return ProfileData(
    id: '',
    name: '',
    description: '',
    terminalFont: '',
    fontSize: 14,
    lineSpacing: 1.0,
    cellWidthScale: 1.0,
    theme: presetTheme('Default'),
    cursorStyle: 'bar',
    boldIsBright: true,
    scrollbackLines: 5000,
    terminalType: 'xterm256',
    bell: 'visual',
    enableBracketedPaste: true,
    enableSgrMouse: true,
    autoWrap: true,
    wordSeparators: r''' /\()"'-:,.;<>~!@#$%^&*|+=[]{}~?│''',
    keyboardMode: 'special',
    isDefault: false,
  );
}

/// Built-in terminal theme presets (mirrors `TerminalTheme::presets()`).
ThemeColors presetTheme(String name) {
  switch (name) {
    case 'Dracula':
      return const ThemeColors(
        bg: 0xFF282A36,
        fg: 0xFFF8F8F2,
        cursor: 0xFFF8F8F2,
        selection: 0xA044475A,
        scrollbarThumb: 0xAF8BE9FD,
        scrollbarThumbHover: 0xFF8BE9FD,
        black: 0xFF21222C,
        red: 0xFFFF5555,
        green: 0xFF50FA7B,
        yellow: 0xFFF1FA8C,
        blue: 0xFF6272FE,
        magenta: 0xFFFF79C6,
        cyan: 0xFF8BE9FD,
        white: 0xFFF8F8F2,
        brightBlack: 0xFF6272A4,
        brightRed: 0xFFFF6E6E,
        brightGreen: 0xFF69FF8C,
        brightYellow: 0xFFFFFFAA,
        brightBlue: 0xFF8296FF,
        brightMagenta: 0xFFFF8CD2,
        brightCyan: 0xFFA0F5FF,
        brightWhite: 0xFFFFFFFF,
      );
    case 'Solarized Dark':
      return const ThemeColors(
        bg: 0xFF002B36,
        fg: 0xFF839496,
        cursor: 0xFF839496,
        selection: 0xA0073642,
        scrollbarThumb: 0xC8839496,
        scrollbarThumbHover: 0xFF268BD2,
        black: 0xFF073642,
        red: 0xFFDC322F,
        green: 0xFF859900,
        yellow: 0xFFB58900,
        blue: 0xFF268BD2,
        magenta: 0xFFD33682,
        cyan: 0xFF2AA198,
        white: 0xFFEEE8D5,
        brightBlack: 0xFF002B36,
        brightRed: 0xFFCB4B16,
        brightGreen: 0xFF586E75,
        brightYellow: 0xFF657B83,
        brightBlue: 0xFF839496,
        brightMagenta: 0xFF6C71C4,
        brightCyan: 0xFF93A1A1,
        brightWhite: 0xFFFDF6E3,
      );
    case 'Monokai':
      return const ThemeColors(
        bg: 0xFF272822,
        fg: 0xFFF8F8F2,
        cursor: 0xFFF8F8F0,
        selection: 0xA049483E,
        scrollbarThumb: 0xAFA6E22E,
        scrollbarThumbHover: 0xFFA6E22E,
        black: 0xFF272822,
        red: 0xFFF92672,
        green: 0xFFA6E22E,
        yellow: 0xFFE6DB74,
        blue: 0xFF66D9EF,
        magenta: 0xFFAE81FF,
        cyan: 0xFFA1EFE4,
        white: 0xFFF8F8F2,
        brightBlack: 0xFF75715E,
        brightRed: 0xFFF92672,
        brightGreen: 0xFFA6E22E,
        brightYellow: 0xFFE6DB74,
        brightBlue: 0xFF66D9EF,
        brightMagenta: 0xFFAE81FF,
        brightCyan: 0xFFA1EFE4,
        brightWhite: 0xFFF9F8F5,
      );
    case 'Nord':
      return const ThemeColors(
        bg: 0xFF2E3440,
        fg: 0xFFD8DEE9,
        cursor: 0xFFD8DEE9,
        selection: 0xA0434C5E,
        scrollbarThumb: 0xB488C0D0,
        scrollbarThumbHover: 0xFF88C0D0,
        black: 0xFF3B4252,
        red: 0xFFBF616A,
        green: 0xFFA3BE8C,
        yellow: 0xFFEBCB8B,
        blue: 0xFF81A1C1,
        magenta: 0xFFB48EAD,
        cyan: 0xFF88C0D0,
        white: 0xFFE5E9F0,
        brightBlack: 0xFF4C566A,
        brightRed: 0xFFBF616A,
        brightGreen: 0xFFA3BE8C,
        brightYellow: 0xFFEBCB8B,
        brightBlue: 0xFF81A1C1,
        brightMagenta: 0xFFB48EAD,
        brightCyan: 0xFF88C0D0,
        brightWhite: 0xFFECEFF4,
      );
    case 'Tokyo Night':
      return const ThemeColors(
        bg: 0xFF1A1B26,
        fg: 0xFFA9B1D6,
        cursor: 0xFFA9B1D6,
        selection: 0xA036394F,
        scrollbarThumb: 0xB47AA2F7,
        scrollbarThumbHover: 0xFF7AA2F7,
        black: 0xFF1A1B26,
        red: 0xFFF7768E,
        green: 0xFF9ECE6A,
        yellow: 0xFFE0AF68,
        blue: 0xFF7AA2F7,
        magenta: 0xFFBB9AF7,
        cyan: 0xFF2AC3DE,
        white: 0xFFA9B1D6,
        brightBlack: 0xFF414868,
        brightRed: 0xFFF7768E,
        brightGreen: 0xFF9ECE6A,
        brightYellow: 0xFFE0AF68,
        brightBlue: 0xFF7AA2F7,
        brightMagenta: 0xFFBB9AF7,
        brightCyan: 0xFF2AC3DE,
        brightWhite: 0xFFC5CAE5,
      );
    case 'Gruvbox Dark':
      return const ThemeColors(
        bg: 0xFF282828,
        fg: 0xFFEBDBB2,
        cursor: 0xFFEBDBB2,
        selection: 0xA03C3836,
        scrollbarThumb: 0xB9D79921,
        scrollbarThumbHover: 0xFFD79921,
        black: 0xFF282828,
        red: 0xFFCC241D,
        green: 0xFF98971A,
        yellow: 0xFFD79921,
        blue: 0xFF458588,
        magenta: 0xFFB16286,
        cyan: 0xFF689D6A,
        white: 0xFFA89984,
        brightBlack: 0xFF928374,
        brightRed: 0xFFFB4934,
        brightGreen: 0xFFB8BB26,
        brightYellow: 0xFFFABD2F,
        brightBlue: 0xFF83A598,
        brightMagenta: 0xFFD3869B,
        brightCyan: 0xFF8EC07C,
        brightWhite: 0xFFEBDBB2,
      );
    default:
      return const ThemeColors(
        bg: 0xFF1E1E1E,
        fg: 0xFFDCDCDC,
        cursor: 0xFFFFFFFF,
        selection: 0x806464FF,
        scrollbarThumb: 0xBEB4B4B4,
        scrollbarThumbHover: 0xFF3B8EEA,
        black: 0xFF000000,
        red: 0xFFCD3131,
        green: 0xFF0DBC79,
        yellow: 0xFFE5E510,
        blue: 0xFF2472C8,
        magenta: 0xFFBC3FBC,
        cyan: 0xFF11A8CD,
        white: 0xFFDCDCDC,
        brightBlack: 0xFF666666,
        brightRed: 0xFFF14C4C,
        brightGreen: 0xFF23D18B,
        brightYellow: 0xFFF5F543,
        brightBlue: 0xFF3B8EEA,
        brightMagenta: 0xFFD670D6,
        brightCyan: 0xFF29B8DB,
        brightWhite: 0xFFFFFFFF,
      );
  }
}

const terminalThemePresetNames = [
  'Default',
  'Dracula',
  'Solarized Dark',
  'Monokai',
  'Nord',
  'Tokyo Night',
  'Gruvbox Dark',
];
