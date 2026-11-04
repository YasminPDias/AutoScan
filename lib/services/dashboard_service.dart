import 'dart:convert';
import 'api_client.dart';
import 'logger_service.dart';
import '../utils/api_error_helper.dart';

class DashboardService {
  static Future<Map<String, dynamic>> buscarResumoDiagnosticos({
    required String token,
  }) async {
    loggerService.d('Buscando resumo de diagnósticos para o dashboard');

    try {
      final response = await ApiClient.get(
        '/dashboard/diagnosticos',
        token: token,
      );

      loggerService.d('Resposta resumo dashboard - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return {'success': true, 'data': data};
      }
      return {
        'success': false,
        'message': ApiErrorHelper.extrairMensagemServidor(
          response.body,
          response.statusCode,
          padrao: 'Não foi possível carregar o resumo.',
        ),
      };
    } catch (e) {
      loggerService.e('Erro ao buscar resumo do dashboard: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  static Future<Map<String, dynamic>> buscarHistoricoSemanal({
    required String token,
  }) async {
    loggerService.d('Buscando histórico semanal para o dashboard');

    try {
      final response = await ApiClient.get(
        '/dashboard/diagnosticos/historico',
        token: token,
      );

      loggerService.d('Resposta histórico semanal - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return {'success': true, 'data': data};
      }
      return {
        'success': false,
        'message': ApiErrorHelper.extrairMensagemServidor(
          response.body,
          response.statusCode,
          padrao: 'Não foi possível carregar o histórico semanal.',
        ),
      };
    } catch (e) {
      loggerService.e('Erro ao buscar histórico semanal do dashboard: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }
}
