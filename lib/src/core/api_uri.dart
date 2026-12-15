/// Builds a backend API URI of the form `<base>/api<path>`.
///
/// Trailing slashes on [baseUrl] are removed, and `/api` is not duplicated when
/// [baseUrl] already ends with it.
Uri buildApiUri(String baseUrl, String path) {
  var base = baseUrl.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  final normalizedPath = path.startsWith('/') ? path : '/$path';
  if (base.endsWith('/api')) {
    return Uri.parse('$base$normalizedPath');
  }
  return Uri.parse('$base/api$normalizedPath');
}
