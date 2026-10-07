import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import '../logger_service.dart';

// Import condicional: a implementação de "recarregar página" só existe de
// verdade na web (usa package:web). Em Android/iOS, cai no stub vazio —
// isso é necessário para o app mobile continuar compilando normalmente,
// já que package:web não compila fora do alvo web.
import 'version_watcher_stub.dart'
    if (dart.library.js_interop) 'version_watcher_web.dart' as platform;

/// Verifica periodicamente se uma versão nova do app foi publicada
/// (comparando build_info.json) e recarrega a página automaticamente
/// quando detecta diferença — sem depender de service worker.
class VersionWatcher {
  static const _checkInterval = Duration(minutes: 5);
  static const _buildInfoPath = '/build_info.json';

  String? _versaoAtual;
  Timer? _timer;

  /// Chame uma vez, cedo no ciclo de vida do app (ex: no main(), logo
  /// após o runApp, ou no initState do widget raiz). Não tem efeito
  /// fora da web.
  void start() {
    if (!kIsWeb) return;

    _buscarVersao().then((v) {
      _versaoAtual = v;
      loggerService.i('VersionWatcher iniciado — versão atual: $v');
    });

    _timer?.cancel();
    _timer = Timer.periodic(_checkInterval, (_) => _checar());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _checar() async {
    final versaoNova = await _buscarVersao();
    if (versaoNova == null) return; // falha de rede — tenta de novo no próximo ciclo

    if (_versaoAtual != null && versaoNova != _versaoAtual) {
      loggerService.i(
        'Nova versão detectada ($_versaoAtual → $versaoNova). Recarregando a página.',
      );
      platform.recarregarPagina();
    }
  }

  Future<String?> _buscarVersao() async {
    try {
      // cache buster na URL: reforço extra além do Cache-Control do nginx,
      // caso algum proxy intermediário não respeite o header direito
      final cacheBuster = DateTime.now().millisecondsSinceEpoch;
      final res = await http
          .get(Uri.parse('$_buildInfoPath?t=$cacheBuster'))
          .timeout(const Duration(seconds: 10));

      if (res.statusCode != 200) return null;

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return data['build']?.toString();
    } catch (_) {
      return null;
    }
  }
}

final versionWatcher = VersionWatcher();