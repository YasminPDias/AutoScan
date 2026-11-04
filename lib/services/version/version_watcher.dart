import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../logger_service.dart';
import '../push_service.dart';
import '../../theme/app_colors.dart';

// Import condicional: a implementação de "recarregar página" só existe de
// verdade na web (usa package:web). Em Android/iOS, cai no stub vazio —
// isso é necessário para o app mobile continuar compilando normalmente,
// já que package:web não compila fora do alvo web.
import 'version_watcher_stub.dart'
    if (dart.library.js_interop) 'version_watcher_web.dart' as platform;

/// Verifica periodicamente se uma versão nova do app foi publicada
/// (comparando build_info.json) e avisa o usuário para atualizar sem
/// interromper diagnósticos, formulários ou uploads em andamento.
class VersionWatcher {
  static const _checkInterval = Duration(minutes: 5);
  static const _buildInfoPath = '/build_info.json';

  String? _versaoAtual;
  String? _versaoNotificada;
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

    if (_versaoAtual != null &&
        versaoNova != _versaoAtual &&
        versaoNova != _versaoNotificada) {
      _versaoNotificada = versaoNova;
      loggerService.i(
        'Nova versão detectada ($_versaoAtual → $versaoNova). Exibindo aviso de atualização.',
      );

      final messenger = scaffoldMessengerKey.currentState;
      if (messenger != null) {
        messenger.showSnackBar(
          SnackBar(
            content: const Text(
              'Uma nova versão do Autex está disponível.',
              style: TextStyle(color: Colors.white),
            ),
            backgroundColor: AppColors.textPrimary,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(minutes: 10),
            action: SnackBarAction(
              label: 'Atualizar agora',
              textColor: AppColors.primaryRed,
              onPressed: () {
                platform.recarregarPagina();
              },
            ),
          ),
        );
      } else {
        platform.recarregarPagina();
      }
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