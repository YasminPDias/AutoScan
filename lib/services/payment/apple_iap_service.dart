import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:autex/models/plano_model.dart';
import 'package:autex/models/plano_preco.dart';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/services/api_client.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/empresa/empresa_service.dart';
import 'package:autex/services/logger_service.dart';
import 'package:autex/services/payment/pagamento_service.dart';

enum EventoIap {
  processando,
  ativado,
  inativo,
  cancelado,
  aguardandoAprovacao,
  nadaARestaurar,
  erro,
}

class ResultadoIap {
  final EventoIap evento;
  final String? codigo;
  final String? mensagem;

  const ResultadoIap(this.evento, {this.codigo, this.mensagem});
}

class AppleIapService {
  AppleIapService._();
  static final instancia = AppleIapService._();

  static const urlGerenciarAssinaturaApple =
      'https://apps.apple.com/account/subscriptions';
  static const urlEulaApple =
      'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';
  static const urlPoliticaPrivacidade =
      'https://app.autex.app.br/politica-privacidade.html';

  /// Não usa dart:io, então compila na Web.
  static bool get suportado =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static const _concluirMesmoComErro = {
    'TRANSACAO_APPLE_EXPIRADA',
    'TRANSACAO_APPLE_REVOGADA',
    'TRANSACAO_APPLE_SUBSTITUIDA',
  };

  final _eventos = StreamController<ResultadoIap>.broadcast();
  Stream<ResultadoIap> get eventos => _eventos.stream;

  final _emAndamento = <String>{};
  StreamSubscription<List<PurchaseDetails>>? _sub;
  List<PlanoPreco> _precos = const [];
  bool _restaurando = false;

  List<PlanoPreco> get precos => _precos;

  /// Chamar uma vez, no boot, antes do runApp.
  void iniciar() {
    if (!suportado || _sub != null) return;
    _sub = InAppPurchase.instance.purchaseStream.listen(
      _aoReceber,
      onError: (Object e) => loggerService.e('purchaseStream: $e'),
    );
  }

  /// Produtos da loja, por ID. Use `price` (já formatado) na tela.
  Future<Map<String, ProductDetails>> carregarProdutos({
    List<PlanoPreco>? precos,
  }) async {
    if (!suportado || !await InAppPurchase.instance.isAvailable()) return {};
    if (precos != null) {
      _precos = precos;
    } else {
      await _carregarPrecos();
    }
    final ids = _precos
        .map((p) => p.appleProductId)
        .whereType<String>()
        .where((id) => id.trim().isNotEmpty)
        .toSet();
    if (ids.isEmpty) return {};
    final r = await InAppPurchase.instance.queryProductDetails(ids);
    if (r.notFoundIDs.isNotEmpty) {
      loggerService.w('Produtos Apple não encontrados: ${r.notFoundIDs}');
    }
    return {for (final p in r.productDetails) p.id: p};
  }

  String? productIdParaPlano(PlanoModel plano) {
    final preco = _precos
        .where(
          (p) =>
              p.planoId == plano.id ||
              (plano.chave != null && p.planoChave == plano.chave),
        )
        .firstOrNull;
    final id = preco?.appleProductId?.trim();
    return (id == null || id.isEmpty) ? null : id;
  }

  /// O resultado chega em [eventos]; o retorno só diz se a compra abriu.
  Future<ResultadoIap?> comprar(
    ProductDetails produto, {
    String? empresaId,
  }) async {
    try {
      final token = await AuthStorage.getToken();
      if (token == null) {
        return const ResultadoIap(
          EventoIap.erro,
          mensagem: 'Entre novamente para continuar.',
        );
      }
      final query = empresaId == null ? '' : '?empresaId=$empresaId';
      final res = await ApiClient.get(
        '/pagamentos/apple/elegibilidade$query',
        token: token,
      );
      final json = _decodeJson(res.body);
      if (res.statusCode != 200 || json['podeComprar'] != true) {
        final codigo = json['codigo']?.toString();
        return ResultadoIap(
          EventoIap.erro,
          codigo: codigo,
          mensagem: _mensagemElegibilidade(
            codigo,
            json['message']?.toString(),
          ),
        );
      }

      final appAccountToken = json['appAccountToken']?.toString();
      if (appAccountToken == null || appAccountToken.isEmpty) {
        return const ResultadoIap(
          EventoIap.erro,
          mensagem: 'Não foi possível preparar sua conta para a compra.',
        );
      }

      // Sobrevive a fechar o app no meio da compra.
      if (empresaId != null) await _salvarEmpresa(empresaId);

      await InAppPurchase.instance.buyNonConsumable(
        purchaseParam: PurchaseParam(
          productDetails: produto,
          // Vira appAccountToken. Sempre enviar.
          applicationUserName: appAccountToken,
        ),
      );
      return null;
    } catch (e) {
      loggerService.e('Compra Apple: $e');
      if (e.toString().contains('storekit_duplicate_product_object')) {
        await reprocessarPendentes();
        return null;
      }
      return const ResultadoIap(
        EventoIap.erro,
        mensagem: 'Não foi possível abrir a compra.',
      );
    }
  }

  Future<void> restaurar() async {
    if (!suportado) return;
    _restaurando = true;
    try {
      await InAppPurchase.instance.restorePurchases();
    } catch (e) {
      _restaurando = false;
      loggerService.e('Restaurar compras: $e');
      _emitir(
        const ResultadoIap(
          EventoIap.erro,
          mensagem: 'Não foi possível restaurar.',
        ),
      );
    }
  }

  /// Chamar após login, no boot logado e ao voltar do background.
  Future<void> reprocessarPendentes() async {
    if (!suportado || await AuthStorage.getToken() == null) return;
    try {
      for (final t in await SK2Transaction.unfinishedTransactions()) {
        final jws = t.receiptData;
        final txInt = int.tryParse(t.id);
        if (jws == null || jws.isEmpty || txInt == null) continue;
        await _confirmar(
          t.id,
          t.productId,
          jws,
          () => SK2Transaction.finish(txInt),
        );
      }
    } catch (e) {
      loggerService.w('Pendentes Apple: $e');
    }
  }

  Future<void> _aoReceber(List<PurchaseDetails> compras) async {
    final eraRestauracao = _restaurando;
    if (compras.isEmpty && eraRestauracao) {
      _restaurando = false;
      _emitir(const ResultadoIap(EventoIap.nadaARestaurar));
      return;
    }
    _restaurando = false;

    for (final c in compras) {
      switch (c.status) {
        case PurchaseStatus.pending:
          // Ex.: "Pedir para Comprar". Não libere nada.
          _emitir(const ResultadoIap(EventoIap.aguardandoAprovacao));
        case PurchaseStatus.canceled:
          _emitir(const ResultadoIap(EventoIap.cancelado));
        case PurchaseStatus.error:
          _emitir(ResultadoIap(EventoIap.erro, mensagem: c.error?.message));
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final id = c.purchaseID;
          if (id == null) continue;
          await _confirmar(
            id,
            c.productID,
            c.verificationData.serverVerificationData,
            () => InAppPurchase.instance.completePurchase(c),
            origemRestauracao: eraRestauracao && c.status == PurchaseStatus.restored,
          );
      }
    }
  }

  Future<void> _confirmar(
    String transactionId,
    String productId,
    String jws,
    Future<void> Function() concluir, {
    bool origemRestauracao = false,
  }) async {
    // A mesma transação pode vir do stream e de reprocessarPendentes().
    if (!_emAndamento.add(transactionId)) return;
    try {
      final token = await AuthStorage.getToken();
      if (token == null) return; // repete depois do login

      if (_precos.isEmpty) await _carregarPrecos();
      final preco = _precos
          .where((p) => p.appleProductId == productId)
          .firstOrNull;
      if (preco == null) {
        _emitir(
          const ResultadoIap(
            EventoIap.erro,
            codigo: 'PRODUTO_APPLE_INVALIDO',
          ),
        );
        return;
      }

      _emitir(const ResultadoIap(EventoIap.processando));
      final empresaId =
          preco.planoChave == 'EMPRESARIAL' ? await _resolverEmpresa(token) : null;

      final res = await ApiClient.post(
        '/pagamentos/apple/confirmar',
        token: token,
        body: {
          'planoId': preco.planoId,
          'productId': productId,
          'transactionId': transactionId,
          'signedTransactionInfo': jws,
          if (empresaId != null) 'empresaId': empresaId,
        },
      );
      final json = _decodeJson(res.body);

      if (res.statusCode == 200) {
        await concluir();
        if (empresaId != null) await _limparEmpresa();
        await _atualizarSessao();
        if (json['status'] == 'ATIVA') {
          _emitir(const ResultadoIap(EventoIap.ativado));
        } else {
          _emitir(
            ResultadoIap(
              origemRestauracao ? EventoIap.nadaARestaurar : EventoIap.inativo,
              mensagem: json['message']?.toString(),
            ),
          );
        }
        return;
      }

      final codigo = json['codigo']?.toString();
      if (_concluirMesmoComErro.contains(codigo)) {
        await concluir();
        await _atualizarSessao();
      }
      _emitir(
        ResultadoIap(
          EventoIap.erro,
          codigo: codigo,
          mensagem: json['message']?.toString(),
        ),
      );
    } catch (e) {
      // NÃO conclui: a transação será reprocessada.
      loggerService.e('Confirmar compra Apple: $e');
      _emitir(
        const ResultadoIap(
          EventoIap.erro,
          mensagem:
              'Pagamento recebido. Estamos confirmando; abra o app novamente em instantes.',
        ),
      );
    } finally {
      _emAndamento.remove(transactionId);
    }
  }

  String _mensagemElegibilidade(String? codigo, String? fallback) {
    return switch (codigo) {
      'ASSINATURA_STRIPE_ATIVA' => 'Você já tem uma assinatura ativa.',
      'PAGAMENTO_EM_ABERTO' =>
        'Você já tem um pagamento aguardando confirmação.',
      _ =>
        fallback ?? 'Você já tem uma assinatura ou um pagamento em andamento.',
    };
  }

  Map<String, dynamic> _decodeJson(String body) {
    if (body.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> _atualizarSessao() async {
    // No EMPRESARIAL a função do usuário muda: renova o JWT antes do status.
    await AuthStorage.atualizarUsuarioDoServidor();
    await AssinaturaStore.instancia.recarregar();
  }

  Future<void> _carregarPrecos() async {
    final r = await PagamentoService.listarPrecos();
    final data = r['data'];
    if (r['success'] == true && data is List<PlanoPreco>) _precos = data;
  }

  Future<String?> _resolverEmpresa(String token) async {
    final chave = _chaveEmpresa;
    if (chave != null) {
      final prefs = await SharedPreferences.getInstance();
      final salva = prefs.getString(chave);
      if (salva != null && salva.isNotEmpty) return salva;
    }
    final vinculada = await AuthStorage.getEmpresaId();
    if (vinculada != null && vinculada.isNotEmpty) return vinculada;
    final pend = await EmpresaService.buscarPendente(token: token);
    return (pend['data'] as Map<String, dynamic>?)?['id']?.toString();
  }

  // Por usuário: duas contas no mesmo aparelho não podem misturar empresas.
  String? get _chaveEmpresa {
    final uid = AuthStorage.getUserIdSync();
    if (uid == null || uid.trim().isEmpty) return null;
    return 'iap_empresa_${uid.trim()}';
  }

  Future<void> _salvarEmpresa(String id) async {
    final chave = _chaveEmpresa;
    if (chave == null) return;
    await (await SharedPreferences.getInstance()).setString(chave, id);
  }

  Future<void> _limparEmpresa() async {
    final chave = _chaveEmpresa;
    if (chave == null) return;
    await (await SharedPreferences.getInstance()).remove(chave);
  }

  void _emitir(ResultadoIap r) => _eventos.add(r);
}
