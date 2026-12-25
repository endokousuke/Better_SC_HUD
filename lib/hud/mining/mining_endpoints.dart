class MiningEndpoints {
  const MiningEndpoints({required this.primary, required this.backup});

  static final defaults = MiningEndpoints(
    primary: Uri.parse('https://sc.mining.tmt.best:8080'),
    backup: Uri.parse('https://api.star-citizen.wiki'),
  );

  final Uri primary;
  final Uri backup;

  static Uri? parse(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return uri.replace(path: '');
  }

  static MiningEndpoints fromSettings(List<String>? values) {
    if (values == null || values.length != 2) return defaults;
    return MiningEndpoints(
      primary: parse(values[0]) ?? defaults.primary,
      backup: parse(values[1]) ?? defaults.backup,
    );
  }

  List<String> toSettings() => [primary.toString(), backup.toString()];
}
