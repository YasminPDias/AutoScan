import 'dart:convert';
import 'package:autex/models/item_historico.dart';
import 'package:autex/models/plano_preco.dart';
import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/models/resultado_troca.dart';
import 'package:autex/services/api_client.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/logger_service.dart';
import 'package:autex/utils/api_error_helper.dart';

class PagamentoService {
  static Future<Map<String, dynamic>> salvarDadosCobranca({
    required String token,
    String? cpf,
    required String telefone,
    required Map<String, String> endereco,
    String? empresaId,
  }) async {
    try {
      final isEmpresa = empresaId != null && empresaId.trim().isNotEmpty;
      final body = <String, dynamic>{
        if (isEmpresa)
          'empresaId': empresaId.trim()
        else if (cpf != null && cpf.trim().isNotEmpty)
          'cpf': cpf.replaceAll(RegExp(r'\D'), ''),
        'telefone': telefone.replaceAll(RegExp(r'\D'), ''),
        'endereco': {
          'cep': endereco['cep']?.replaceAll(RegExp(r'\D'), '') ?? '',
          'logradouro': endereco['logradouro']?.trim() ?? '',
          'numero': endereco['numero']?.trim() ?? '',
          if (endereco['complemento'] != null && endereco['complemento']!.trim().isNotEmpty)
            'complemento': endereco['complemento']!.trim(),
          'bairro': endereco['bairro']?.trim() ?? '',
          'cidade': endereco['cidade']?.trim() ?? '',
          'estado': endereco['estado']?.trim().toUpperCase() ?? '',
        },
      };

      final response = await ApiClient.post(
        '/pagamentos/dados-cobranca',
        token: token,
        body: body,
      );
      loggerService.d('salvarDadosCobranca → ${response.statusCode}');
      if (_ok(response.statusCode)) {
        return {'success': true, 'data': jsonDecode(response.body)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('salvarDadosCobranca erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  static Future<Map<String, dynamic>> criarSetupIntent({
    required String token,
    String? empresaId,
  }) async {
    try {
      final response = await ApiClient.post(
        '/pagamentos/setup-intent',
        token: token,
        body: {if (empresaId != null) 'empresaId': empresaId},
      );
      loggerService.d('criarSetupIntent → ${response.statusCode}');
      if (_ok(response.statusCode)) {
        return {'success': true, 'data': jsonDecode(response.body)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('criarSetupIntent erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// `intervalo` passou a ser obrigatório no backend (MENSAL | TRIMESTRAL |
  /// SEMESTRAL | ANUAL). Hoje só MENSAL está ativo; os outros devolvem 404
  /// "Combinação de plano e intervalo indisponível" até serem ligados por
  /// UPDATE em plano_preco.
  static Future<Map<String, dynamic>> assinar({
    required String token,
    required String planoId,
    required String intervalo,
    required String metodoPagamento,
    String? paymentMethodId,
    String? setupIntentId,
    String? empresaId,
  }) async {
    try {
      final response = await ApiClient.post(
        '/pagamentos/assinar',
        token: token,
        body: {
          'planoId': planoId,
          'intervalo': intervalo,
          'metodoPagamento': metodoPagamento,
          if (paymentMethodId != null) 'paymentMethodId': paymentMethodId,
          if (setupIntentId != null) 'setupIntentId': setupIntentId,
          if (empresaId != null) 'empresaId': empresaId,
        },
      );
      loggerService.d('assinar → ${response.statusCode}');

      if (_ok(response.statusCode)) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        return {'success': true, 'resultado': ResultadoAssinatura.deJson(json)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('assinar erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// Polling da tela "aguardando pagamento".
  ///
  /// Pix compensa em segundos: sem isto o cliente paga, volta pro app e
  /// nada acontece. Boleto leva dias — ali o polling não ajuda, o que vale
  /// é o cliente sair e voltar depois.
  static Future<Map<String, dynamic>> consultarStatus({
    String? token,
    String? empresaId,
  }) async {
    try {
      final tokenAtual = await AuthStorage.getToken() ?? token ?? '';
      if (tokenAtual.isEmpty) {
        return {
          'success': false,
          'statusCode': 401,
          'message': 'Sessão expirada.',
        };
      }
      final path = empresaId != null
          ? '/pagamentos/status?empresaId=$empresaId'
          : '/pagamentos/status';
      final response = await ApiClient.get(path, token: tokenAtual);

      if (_ok(response.statusCode)) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        return {'success': true, 'status': StatusPagamento.deJson(json)};
      }
      return {
        ..._erro(response.body),
        'statusCode': response.statusCode,
      };
    } catch (e) {
      loggerService.e('consultarStatus erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// Abandona uma cobrança PENDENTE para liberar nova tentativa com outro
  /// método. O backend recusa com PAGAMENTO_JA_CONFIRMADO se o dinheiro já
  /// entrou — nesse caso a assinatura vai ativar sozinha pelo webhook.
  static Future<Map<String, dynamic>> cancelarPendente({
    required String token,
    String? empresaId,
  }) async {
    try {
      final path = empresaId != null
          ? '/pagamentos/pendente?empresaId=$empresaId'
          : '/pagamentos/pendente';
      final response = await ApiClient.delete(path, token: token);
      loggerService.d('cancelarPendente → ${response.statusCode}');
      if (_ok(response.statusCode)) {
        return {'success': true, 'data': jsonDecode(response.body)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('cancelarPendente erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  static Future<Map<String, dynamic>> cancelar({
    required String token,
    String? empresaId,
  }) async {
    try {
      final path = empresaId != null
          ? '/pagamentos/cancelar?empresaId=$empresaId'
          : '/pagamentos/cancelar';
      final response = await ApiClient.delete(path, token: token);
      loggerService.d('cancelar → ${response.statusCode}');
      if (_ok(response.statusCode)) {
        return {'success': true, 'data': jsonDecode(response.body)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('cancelar erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  // ─────────────────────── Troca de plano ───────────────────────

  /// Upgrade (imediato, com proração) ou downgrade (próximo ciclo).
  ///
  /// Quem decide a direção é o backend, comparando os preços. O app só
  /// informa o plano destino e, quando for upgrade avulso, como pagar a
  /// diferença.
  static Future<Map<String, dynamic>> trocarPlano({
    required String token,
    required String planoId,
    String? metodoPagamento,
    String? paymentMethodId,
    String? setupIntentId,
    String? empresaId,
  }) async {
    try {
      final response = await ApiClient.post(
        '/pagamentos/trocar-plano',
        token: token,
        body: {
          'planoId': planoId,
          if (metodoPagamento != null) 'metodoPagamento': metodoPagamento,
          if (paymentMethodId != null) 'paymentMethodId': paymentMethodId,
          if (setupIntentId != null) 'setupIntentId': setupIntentId,
          if (empresaId != null) 'empresaId': empresaId,
        },
      );
      loggerService.d('trocarPlano → ${response.statusCode}');

      if (_ok(response.statusCode)) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        return {'success': true, 'troca': ResultadoTroca.deJson(json)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('trocarPlano erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// Desfaz uma troca agendada de forma idempotente.
  ///
  /// Resposta 200: { cancelado: true } ou { cancelado: false }.
  /// Ambos são tratados como sucesso local.
  static Future<Map<String, dynamic>> cancelarTroca({
    required String token,
    String? empresaId,
  }) async {
    try {
      final path = empresaId != null
          ? '/pagamentos/trocar-plano?empresaId=$empresaId'
          : '/pagamentos/trocar-plano';
      final response = await ApiClient.delete(path, token: token);
      loggerService.d('cancelarTroca → ${response.statusCode}');
      if (_ok(response.statusCode)) {
        final data = jsonDecode(response.body);
        final cancelado = data is Map ? (data['cancelado'] != false) : true;
        return {'success': true, 'data': data, 'cancelado': cancelado};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('cancelarTroca erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// GET /pagamentos/precos — Lista os preços e planos cadastrados (Seção 14.2)
  static Future<Map<String, dynamic>> listarPrecos({String? token}) async {
    try {
      final tk = (token != null && token.isNotEmpty)
          ? token
          : (await AuthStorage.getToken() ?? '');
      final path = '/pagamentos/precos';
      final response = await ApiClient.get(path, token: tk);
      loggerService.d('listarPrecos → ${response.statusCode}');
      if (_ok(response.statusCode)) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          final precos = decoded
              .map((e) => PlanoPreco.fromJson(e as Map<String, dynamic>))
              .toList();
          return {'success': true, 'data': precos, 'raw': decoded};
        }
        return {'success': true, 'data': decoded};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('listarPrecos erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }


  // ─────────────────── Troca de cartão / forma de pagamento ───────────────────

  /// Substitui o cartão da subscription recorrente.
  ///
  /// O SetupIntent precisa estar CONFIRMADO antes da chamada — o backend
  /// recusa SetupIntent incompleto ou de outro Customer. Não gera cobrança
  /// nem mexe no vencimento.
  static Future<Map<String, dynamic>> trocarCartao({
    required String token,
    required String setupIntentId,
    String? empresaId,
  }) async {
    try {
      final response = await ApiClient.post(
        '/pagamentos/trocar-cartao',
        token: token,
        body: {
          'setupIntentId': setupIntentId,
          if (empresaId != null) 'empresaId': empresaId,
        },
      );
      loggerService.d('trocarCartao → ${response.statusCode}');
      if (_ok(response.statusCode) || response.statusCode == 204) {
        return {'success': true, 'data': _jsonOuVazio(response.body)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('trocarCartao erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  /// Migra entre CARTAO, BOLETO e PIX sem cancelar a assinatura.
  ///
  /// Cartão → boleto/pix vale no próximo ciclo (`metodoPagamentoAgendado`).
  /// Boleto/pix → cartão exige `setupIntentId` confirmado.
  static Future<Map<String, dynamic>> trocarMetodo({
    required String token,
    required String metodoPagamento,
    String? setupIntentId,
    String? empresaId,
  }) async {
    try {
      final response = await ApiClient.post(
        '/pagamentos/trocar-metodo',
        token: token,
        body: {
          'metodoPagamento': metodoPagamento,
          if (setupIntentId != null) 'setupIntentId': setupIntentId,
          if (empresaId != null) 'empresaId': empresaId,
        },
      );
      loggerService.d('trocarMetodo → ${response.statusCode}');
      if (_ok(response.statusCode) || response.statusCode == 204) {
        return {'success': true, 'data': _jsonOuVazio(response.body)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('trocarMetodo erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  // ─────────────────────────── Internos ───────────────────────────

  static bool _ok(int status) => status == 200 || status == 201;

  /// As rotas de troca podem responder 204/corpo vazio; o estado real vem
  /// depois do `/status`.
  static Map<String, dynamic> _jsonOuVazio(String body) {
    if (body.trim().isEmpty) return const {};
    try {
      final j = jsonDecode(body);
      return j is Map<String, dynamic> ? j : const {};
    } catch (_) {
      return const {};
    }
  }

  /// A versão anterior extraía SÓ `message` e descartava o resto.
  ///
  /// O backend agora manda erro estruturado — em PAGAMENTO_EM_ABERTO vêm
  /// `assinaturaId`, `urlFatura` e `expiraEm`, que são o que permite reabrir
  /// o boleto existente em vez de mostrar "erro, tente novamente". Sem
  /// preservar esses campos, o cliente fica sem saída.
  static Map<String, dynamic> _erro(String body, [int statusCode = 500]) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      return {
        'success': false,
        'message': ApiErrorHelper.limparMensagem(
          json['message'],
          padrao: 'Não foi possível processar o pagamento.',
        ),
        'codigo': json['codigo']?.toString(),
        'erro': json, // payload completo, pra quem precisar dos extras
      };
    } catch (_) {
      return {
        'success': false,
        'message': ApiErrorHelper.extrairMensagemServidor(
          body,
          statusCode,
          padrao: 'Não foi possível processar o pagamento.',
        ),
      };
    }
  }
  // ─────────────────────────── Renovação ───────────────────────────
//
// Adicionar ao PagamentoService (lib/services/payment/pagamento_service.dart),
// junto dos outros métodos estáticos.

  /// Renova a assinatura atual antes do vencimento.
  ///
  /// Plano e intervalo vêm da assinatura existente — o cliente está renovando
  /// o que já tem. Só o método pode mudar: é assim que se troca de boleto
  /// para cartão sem cancelar nada.
  static Future<Map<String, dynamic>> renovar({
    required String token,
    required String metodoPagamento,
    String? paymentMethodId,
    String? setupIntentId,
    String? empresaId,
  }) async {
    try {
      final response = await ApiClient.post(
        '/pagamentos/renovar',
        token: token,
        body: {
          'metodoPagamento': metodoPagamento,
          if (paymentMethodId != null) 'paymentMethodId': paymentMethodId,
          if (setupIntentId != null) 'setupIntentId': setupIntentId,
          if (empresaId != null) 'empresaId': empresaId,
        },
      );
      loggerService.d('renovar → ${response.statusCode}');

      if (_ok(response.statusCode)) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        return {'success': true, 'resultado': ResultadoAssinatura.deJson(json)};
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('renovar erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }

  // ─────────────────────── Histórico ───────────────────────
//
// Adicionar ao PagamentoService (lib/services/payment/pagamento_service.dart).

  /// Pagamentos do próprio cliente, do mais recente para o mais antigo.
  static Future<Map<String, dynamic>> historico({
    required String token,
    String? empresaId,
  }) async {
    try {
      final path = empresaId != null
          ? '/pagamentos/historico?empresaId=$empresaId'
          : '/pagamentos/historico';
      final response = await ApiClient.get(path, token: token);

      if (_ok(response.statusCode)) {
        final lista = jsonDecode(response.body) as List<dynamic>;
        return {
          'success': true,
          'pagamentos': lista
              .map((e) => ItemHistorico.deJson(e as Map<String, dynamic>))
              .toList(),
        };
      }
      return _erro(response.body);
    } catch (e) {
      loggerService.e('historico erro: $e');
      return {'success': false, 'message': ApiErrorHelper.formatarErroRede(e)};
    }
  }
}