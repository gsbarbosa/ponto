import 'package:shared_preferences/shared_preferences.dart';

import 'force_reload_stub.dart' if (dart.library.js_interop) 'force_reload_web.dart';

export 'force_reload_stub.dart' if (dart.library.js_interop) 'force_reload_web.dart'
    show forceReload;

/// Identificador desta compilação. O workflow de deploy passa
/// `--dart-define=BUILD_ID=<sha do commit>` e grava o mesmo valor em `build-id.txt`.
/// Em desenvolvimento fica 'dev' e a checagem de atualização é ignorada.
const kBuildId = String.fromEnvironment('BUILD_ID', defaultValue: 'dev');

/// Quantas operações que não podem ser interrompidas (ex.: salvar um ponto) estão
/// rodando. Enquanto for > 0, o app não se recarrega sozinho.
int operacoesCriticasEmAndamento = 0;

const _kPrefsTentativaAtualizacao = 'ponto_update_tentativa';
const _intervaloEntreTentativas = Duration(minutes: 10);

/// Retorna o identificador da versão nova se o servidor tem uma versão diferente
/// da que está rodando; senão null (sem versão nova, offline ou ambiente de dev).
Future<String?> versaoNovaDisponivel() async {
  if (kBuildId == 'dev') return null;
  final remoto = await fetchRemoteBuildId();
  if (remoto == null || remoto == kBuildId) return null;
  return remoto;
}

/// Evita loop de recarregamentos (ex.: CDN ainda servindo arquivos antigos):
/// para um mesmo identificador remoto, só autoriza uma atualização automática
/// a cada 10 minutos. Registra a tentativa quando autoriza.
Future<bool> autorizarAtualizacaoAutomatica(String remoto) async {
  final prefs = await SharedPreferences.getInstance();
  final agora = DateTime.now().millisecondsSinceEpoch;
  final guardado = prefs.getString(_kPrefsTentativaAtualizacao);
  if (guardado != null) {
    final partes = guardado.split('|');
    final ms = partes.length == 2 ? int.tryParse(partes[1]) : null;
    if (partes.first == remoto &&
        ms != null &&
        agora - ms < _intervaloEntreTentativas.inMilliseconds) {
      return false;
    }
  }
  await prefs.setString(_kPrefsTentativaAtualizacao, '$remoto|$agora');
  return true;
}
