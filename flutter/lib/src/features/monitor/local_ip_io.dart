import 'dart:io';

String? _cached;
Future<String?>? _inflight;

/// Best-effort local IPv4 address for the local terminal monitor header.
Future<String?> localIpv4Address() {
  final cached = _cached;
  if (cached != null) return Future.value(cached);
  return _inflight ??= _load().whenComplete(() => _inflight = null);
}

Future<String?> _load() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    String? fallback;
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        final ip = address.address;
        if (address.isLoopback || address.isLinkLocal) continue;
        if (ip.startsWith('169.254.')) continue;
        if (ip.startsWith('10.') ||
            ip.startsWith('192.168.') ||
            _isPrivate172(ip)) {
          _cached = ip;
          return ip;
        }
        fallback ??= ip;
      }
    }
    _cached = fallback;
    return fallback;
  } catch (_) {
    return null;
  }
}

bool _isPrivate172(String ip) {
  if (!ip.startsWith('172.')) return false;
  final parts = ip.split('.');
  if (parts.length < 2) return false;
  final second = int.tryParse(parts[1]);
  return second != null && second >= 16 && second <= 31;
}
