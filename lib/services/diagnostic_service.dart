import 'dart:convert';
import 'api_client.dart';
import 'logger_service.dart';
import '../utils/api_error_helper.dart';

class DiagnosticService {
  /// POST /diagnostico-ia/processar — Salvar dados e processar diagnóstico com IA
  static Future<Map<String, dynamic>> processarDiagnostico({
    required String token,
    required String codigoODB2,
    required String marcaVeiculo,
    required String modeloVeiculo,
    required int anoVeiculo,
    required String sintomas,
    required String tipoSolicitante,
    required bool urgencia,
    required String usuarioId,
  }) async {
    loggerService.d(
      'Iniciando diagnóstico para: $marcaVeiculo $modeloVeiculo ($anoVeiculo) '
      '- Código ODB2: $codigoODB2',
    );

    try {
      final response = await ApiClient.post(
        '/diagnostico-ia/processar',
        token: token,
        timeout: ApiClient.longTimeout,
        body: {
          'codigoODB2': codigoODB2,
          'marcaVeiculo': marcaVeiculo,
          'modeloVeiculo': modeloVeiculo,
          'anoVeiculo': anoVeiculo,
          'sintomas': sintomas,
          'tipoSolicitante': tipoSolicitante,
          'urgencia': urgencia,
          'usuarioId': usuarioId,
        },
      );

      loggerService.d('Resposta de diagnóstico - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        loggerService.i('Diagnóstico processado com sucesso');
        return {'success': true, 'data': data};
      } else {
        loggerService.w(
          'Falha ao processar diagnóstico - Status: ${response.statusCode}',
        );
        return {
          'success': false,
          'message': _extractError(response.body, response.statusCode),
        };
      }
    } catch (e) {
      loggerService.e('processarDiagnostico erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// POST /diagnostico-ia — Criar novo diagnóstico sem passar pelo fluxo de IA (AIDiagnosticoCriacaoDTO)
  static Future<Map<String, dynamic>> criarDiagnosticoManual({
    required String token,
    required String diagnostico,
    required String status, // PENDENTE, EM_ANALISE, CONCLUIDO, INCONCLUSIVO
    required String dadosParaDiagnosticoId,
  }) async {
    loggerService.d('Criando diagnóstico manual');

    try {
      final response = await ApiClient.post(
        '/diagnostico-ia',
        token: token,
        body: {
          'diagnostico': diagnostico,
          'status': status,
          'dadosParaDiagnosticoId': dadosParaDiagnosticoId,
        },
      );

      loggerService.d('Resposta criar diagnóstico - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return {'success': true, 'data': data};
      }
      return {
        'success': false,
        'message': _extractError(response.body, response.statusCode),
      };
    } catch (e) {
      loggerService.e('criarDiagnosticoManual erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// GET /diagnostico-ia — todos os diagnósticos (ADMIN/ASSISTENTE)
  static Future<Map<String, dynamic>> buscarTodoHistorico({
    required String token,
  }) async {
    loggerService.d('Buscando todo o histórico de diagnósticos (admin)');

    try {
      // Tenta primeiro /diagnostico-ia (conforme Swagger) e depois /diagnostico-ia/historico como fallback
      var response = await ApiClient.get('/diagnostico-ia', token: token);
      if (response.statusCode != 200 && response.statusCode != 201) {
        response = await ApiClient.get('/diagnostico-ia/historico', token: token);
      }

      loggerService.d('Resposta todo histórico - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is List) return {'success': true, 'data': data};
        return {'success': true, 'data': [data]};
      }
      return {
        'success': false,
        'message': _extractError(response.body, response.statusCode),
      };
    } catch (e) {
      loggerService.e('buscarTodoHistorico erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// GET /diagnostico-ia/historico/me — histórico do usuário autenticado
  static Future<Map<String, dynamic>> buscarMeuHistorico({
    required String token,
    int pagina = 1,
    int porPagina = 10,
  }) async {
    loggerService.d('Buscando histórico de diagnósticos do usuário (página $pagina)');

    try {
      final response = await ApiClient.get(
        '/diagnostico-ia/historico/me?pagina=$pagina&porPagina=$porPagina',
        token: token,
      );

      loggerService.d('Resposta de histórico - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        loggerService.i('Histórico de diagnósticos carregado com sucesso');

        if (data is List) return {'success': true, 'data': data};

        // backend retorna objeto paginado { dados: [...], total, pagina... }
        if (data is Map && data.containsKey('dados')) {
          final lista = data['dados'] as List? ?? [];
          return {'success': true, 'data': lista, 'total': data['total']};
        }

        return {'success': true, 'data': [data]};
      } else {
        loggerService.w(
          'Falha ao buscar histórico - Status: ${response.statusCode}',
        );
        return {
          'success': false,
          'message': _extractError(response.body, response.statusCode),
        };
      }
    } catch (e) {
      loggerService.e('buscarMeuHistorico erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// GET /diagnostico-ia/historico/usuario/{usuarioId} — buscar histórico de um usuário específico (ADMIN)
  static Future<Map<String, dynamic>> buscarHistoricoPorUsuario({
    required String token,
    required String usuarioId,
  }) async {
    loggerService.d('Buscando histórico para usuário: $usuarioId');

    try {
      final response = await ApiClient.get(
        '/diagnostico-ia/historico/usuario/$usuarioId',
        token: token,
      );

      loggerService.d('Resposta histórico por usuário - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is List) return {'success': true, 'data': data};
        return {'success': true, 'data': [data]};
      }
      return {
        'success': false,
        'message': _extractError(response.body, response.statusCode),
      };
    } catch (e) {
      loggerService.e('buscarHistoricoPorUsuario erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  static Future<Map<String, dynamic>> buscarDiagnosticosAbertosAdmin({
  required String token,
  int pagina = 1,
  int porPagina = 10,
}) async {
  try {
    final response = await ApiClient.get(
      '/diagnostico-ia/abertos/admin?pagina=$pagina&porPagina=$porPagina',
      token: token,
    );
    loggerService.d('buscarDiagnosticosAbertosAdmin → ${response.statusCode}');
    if (response.statusCode == 200) {
      return {'success': true, 'data': jsonDecode(response.body)};
    }
    return {
      'success': false,
      'message': _extractError(response.body, response.statusCode),
    };
  } catch (e) {
    loggerService.e('buscarDiagnosticosAbertosAdmin erro: $e');
    return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
  }
}

static Future<Map<String, dynamic>> buscarMeusDiagnosticosAbertos({
  required String token,
}) async {
  loggerService.d('Buscando diagnósticos em aberto do usuário');
  try {
    final response = await ApiClient.get(
      '/diagnostico-ia/abertos/me',
      token: token,
    );
    loggerService.d('Resposta diagnósticos em aberto - Status: ${response.statusCode}');
    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = jsonDecode(response.body);
      // backend retorna objeto paginado { dados: [...], total, pagina... }
      if (data is List) return {'success': true, 'data': data};
      final lista = data['dados'] as List? ?? [];
      return {'success': true, 'data': lista};
    }
    return {
      'success': false,
      'message': _extractError(response.body, response.statusCode),
    };
  } catch (e) {
    loggerService.e('buscarMeusDiagnosticosAbertos erro: $e');
    return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
  }
}
  /// GET /diagnostico-ia/{id} — Buscar diagnóstico por ID
  static Future<Map<String, dynamic>> buscarDiagnosticoPorId({
    required String token,
    required String diagnosticoId,
  }) async {
    loggerService.d('Buscando diagnóstico por ID: $diagnosticoId');

    try {
      final response = await ApiClient.get(
        '/diagnostico-ia/$diagnosticoId',
        token: token,
      );

      loggerService.d('Resposta buscar por ID - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return {'success': true, 'data': data};
      }
      return {
        'success': false,
        'message': _extractError(response.body, response.statusCode),
      };
    } catch (e) {
      loggerService.e('buscarDiagnosticoPorId erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// PUT /diagnostico-ia/{id} — Atualizar diagnóstico existente
  static Future<Map<String, dynamic>> atualizarDiagnostico({
    required String token,
    required String diagnosticoId,
    required String diagnostico,
    required String status,
    required String dadosParaDiagnosticoId,
  }) async {
    loggerService.d('Atualizando diagnóstico: $diagnosticoId');

    try {
      final response = await ApiClient.put(
        '/diagnostico-ia/$diagnosticoId',
        token: token,
        body: {
          'diagnostico': diagnostico,
          'status': status,
          'dadosParaDiagnosticoId': dadosParaDiagnosticoId,
        },
      );

      loggerService.d('Resposta de atualização - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return {'success': true, 'data': data};
      } else {
        return {
          'success': false,
          'message': _extractError(response.body, response.statusCode),
        };
      }
    } catch (e) {
      loggerService.e('atualizarDiagnostico erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// DELETE /diagnostico-ia/{id} — Deletar diagnóstico por ID
  static Future<Map<String, dynamic>> deletarDiagnostico({
    required String token,
    required String diagnosticoId,
  }) async {
    loggerService.d('Deletando diagnóstico: $diagnosticoId');

    try {
      final response = await ApiClient.delete(
        '/diagnostico-ia/$diagnosticoId',
        token: token,
      );

      loggerService.d('Resposta deletar diagnóstico - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 204) {
        return {'success': true, 'message': 'Diagnóstico deletado com sucesso.'};
      }
      return {
        'success': false,
        'message': _extractError(response.body, response.statusCode),
      };
    } catch (e) {
      loggerService.e('deletarDiagnostico erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  static String _extractError(String body, [int statusCode = 500]) {
    return ApiErrorHelper.extrairMensagemServidor(
      body,
      statusCode,
      padrao: 'Não foi possível processar o diagnóstico. Tente novamente.',
    );
  }
}