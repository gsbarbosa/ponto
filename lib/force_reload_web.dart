import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Arquivos que o navegador pode ter em cache HTTP (o GitHub Pages manda
/// `max-age=600`). Antes de recarregar, forçamos o download das versões novas.
const _arquivosParaRenovar = <String>[
  'flutter_bootstrap.js',
  'flutter.js',
  'main.dart.js',
  'version.json',
  'manifest.json',
  'assets/AssetManifest.bin.json',
  'assets/FontManifest.json',
];

Uri _base() => Uri.parse(web.document.baseURI);

/// Lê o identificador da versão publicada (`build-id.txt`), ignorando qualquer cache.
/// Retorna null se o arquivo não existir ou se a resposta não for um identificador.
Future<String?> fetchRemoteBuildId() async {
  try {
    final url = _base().resolve('build-id.txt?t=${DateTime.now().millisecondsSinceEpoch}');
    final res = await web.window
        .fetch(url.toString().toJS, web.RequestInit(cache: 'no-store'))
        .toDart
        .timeout(const Duration(seconds: 8));
    if (!res.ok) return null;
    final texto = (await res.text().toDart).toDart.trim();
    if (texto.isEmpty || texto.length > 64 || texto.contains('<')) return null;
    return texto;
  } catch (_) {
    return null;
  }
}

Future<void> _tentar(Future<void> Function() acao) async {
  try {
    await acao().timeout(const Duration(seconds: 6));
  } catch (_) {
    // Atualização é "melhor esforço": nunca impede o reload final.
  }
}

/// Atualiza o app de verdade: remove service workers/caches antigos, baixa de novo os
/// arquivos principais ignorando o cache HTTP e só então recarrega a página.
Future<void> forceReload() async {
  await _tentar(() async {
    final regs = await web.window.navigator.serviceWorker.getRegistrations().toDart;
    for (final r in regs.toDart) {
      await r.unregister().toDart;
    }
  });
  await _tentar(() async {
    final chaves = await web.window.caches.keys().toDart;
    for (final k in chaves.toDart) {
      await web.window.caches.delete(k.toDart).toDart;
    }
  });
  await _tentar(() async {
    final base = _base();
    await Future.wait(_arquivosParaRenovar.map((nome) async {
      try {
        await web.window
            .fetch(base.resolve(nome).toString().toJS, web.RequestInit(cache: 'reload'))
            .toDart;
      } catch (_) {}
    }));
  });
  web.window.location.reload();
}
