/// Fora do web (Android/iOS/desktop) não há "página" para recarregar.
Future<String?> fetchRemoteBuildId() async => null;

Future<void> forceReload() async {
  // No-op fora do web.
}
