/// Validates URLs passed to an external browser/handler.
///
/// Mirrors the Rust-side policy in `rsterm-platform`: only `http`, `https` and
/// `mailto` URLs are allowed, with a small length bound and no control
/// characters. Returns an error message, or `null` when the URL is valid.
String? validateExternalUrl(String input) {
  if (input.isEmpty || input.length > 4096) return 'Invalid URL';
  if (input.runes.any((rune) => rune < 0x20 || rune == 0x7f)) {
    return 'URL contains control characters';
  }
  final url = input.trim();
  final colon = url.indexOf(':');
  if (colon <= 0) return 'URL is missing a scheme';
  final scheme = url.substring(0, colon).toLowerCase();
  if (scheme != 'http' && scheme != 'https' && scheme != 'mailto') {
    return 'Unsupported URL scheme: $scheme';
  }
  final rest = url.substring(colon + 1);
  if (rest.trim().isEmpty) return 'URL is empty';
  if (scheme == 'http' || scheme == 'https') {
    if (!rest.startsWith('//')) return 'URL is missing a host';
    final authority = rest.substring(2).split(RegExp(r'[/?#]')).first;
    if (authority.trim().isEmpty) return 'URL is missing a host';
  }
  return null;
}

String normalizedExternalUrl(String input) => input.trim();
