/// Normalize an HTTPS address or encode a search phrase as a Google query.
/// The native view independently enforces HTTPS and public-domain restrictions.
Uri? browserAddress(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;

  // Explicit URL schemes are never reinterpreted as search text.
  if (text.contains('://')) {
    if (!text.toLowerCase().startsWith('https://')) return null;
    return _validatedHttps(Uri.tryParse(text));
  }

  // Distinguish a bare domain (including an optional numeric port) from a
  // scheme-like string such as javascript:alert(1) or file:/etc/passwd.
  final looksLikeDomain = !text.contains(RegExp(r'\s')) &&
      RegExp(r'^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+(?:\:\d+)?(?:[/?#].*)?$')
          .hasMatch(text);
  final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(text);
  if (hasScheme && !looksLikeDomain) return null;

  if (looksLikeDomain) {
    return _validatedHttps(Uri.tryParse('https://$text'));
  }

  // Uri.https encodes the full phrase in a query parameter. User input cannot
  // choose a custom scheme, add credentials, or alter the destination host.
  return Uri.https('www.google.com', '/search', {'q': text});
}

Uri? _validatedHttps(Uri? uri) {
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      !RegExp(r'^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$').hasMatch(uri.host) ||
      !RegExp(r'[a-zA-Z]').hasMatch(uri.host) ||
      uri.host.toLowerCase().endsWith('.localhost')) {
    return null;
  }
  return uri;
}
