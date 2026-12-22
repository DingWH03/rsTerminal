import 'dart:io' show Platform;

bool get appIsWeb => false;
bool get appIsAndroid => Platform.isAndroid;
bool get appIsIOS => Platform.isIOS;
bool get appIsLinux => Platform.isLinux;
bool get appIsWindows => Platform.isWindows;
bool get appIsMacOS => Platform.isMacOS;
String get appPathSeparator => Platform.pathSeparator;
String? appEnvironment(String key) => Platform.environment[key];
