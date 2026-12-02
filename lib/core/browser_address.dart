/// Normalize a URL or turn a search phrase into a HTTPS search request.
/// The native view independently enforces HTTPS and public-domain restrictions.
Uri? browserAddress(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;

  // An explicit scheme is never reinterpreted as a search phrase. In
  // particular, cleartext, file:, javascript: and custom schemes stay denied.
  final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(text);
  if (hasScheme) {
    if (!text.toLowerCase().startsWith('https://')) return null;
    return _validatedHttps(Uri.tryParse(text));
  }

  // Recognize a domain, optionally followed by a port, path, query or fragment.
  final candidate = Uri.tryParse('https://$text');
  final host = candidate?.host ?? '';
  final isDomain = !text.contains(RegExp(r'\s')) &&
      RegExp(r'^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$').hasMatch(host) &&
      RegExp(r'[a-zA-Z]').hasMatch(host);
  if (isDomain) return _validatedHttps(candidate);

  // Uri.https encodes the search phrase as a query parameter; user input
  // cannot choose a custom scheme or inject destination credentials.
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
