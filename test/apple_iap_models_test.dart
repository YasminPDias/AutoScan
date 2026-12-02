import 'package:flutter_test/flutter_test.dart';
import 'package:autex/models/item_historico.dart';
import 'package:autex/models/plano_preco.dart';
import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/screens/payment/troca_pagamento_flow.dart';

void main() {
  tearDown(() {
    AssinaturaStore.instancia.limpar();
  });

  test('PlanoPreco parseia appleProductId opcional corretamente', () {
    final comApple = PlanoPreco.fromJson({
      'planoId': 'p1',
      'planoChave': 'PRO',
      'planoNome': 'Pro',
      'intervalo': 'MENSAL',
      'meses': 1,
      'valorCentavos': 4990,
      'metodosDisponiveis': ['CARTAO'],
      'appleProductId': 'com.autex.autex.pro.mensal',
    });
    final semApple = PlanoPreco.fromJson({
      'planoId': 'p0',
      'planoChave': 'FREE',
      'planoNome': 'Free',
      'intervalo': 'MENSAL',
      'meses': 1,
      'valorCentavos': 0,
      'metodosDisponiveis': [],
      'appleProductId': null,
    });

    expect(comApple.appleProductId, 'com.autex.autex.pro.mensal');
    expect(semApple.appleProductId, isNull);
  });

  test('StatusPagamento identifica assinatura Apple e renovaAutomaticamente', () {
    final appleAtiva = StatusPagamento.deJson({
      'assinaturaId': 'a1',
      'provedor': 'APPLE',
      'status': 'ATIVA',
      'temAcesso': true,
      'planoChave': 'PRO',
      'metodoPagamento': 'APPLE_IAP',
      'proximoVencimento':
          DateTime.now().add(const Duration(days: 2)).toIso8601String(),
      'cancelamentoAgendado': false,
    });
    final appleCancelada = StatusPagamento.deJson({
      'assinaturaId': 'a1',
      'provedor': 'APPLE',
      'status': 'ATIVA',
      'temAcesso': true,
      'planoChave': 'PRO',
      'metodoPagamento': 'APPLE_IAP',
      'proximoVencimento':
          DateTime.now().add(const Duration(days: 2)).toIso8601String(),
      'cancelamentoAgendado': true,
    });

    expect(appleAtiva.isApple, isTrue);
    expect(appleAtiva.metodoPagamento, isNull);
    expect(appleAtiva.renovaAutomaticamente, isTrue);
    expect(TrocaPagamentoFlow.podeGerenciar(appleAtiva), isFalse);

    expect(appleCancelada.isApple, isTrue);
    expect(appleCancelada.renovaAutomaticamente, isFalse);

    AssinaturaStore.instancia.status.value = appleCancelada;
    expect(AssinaturaStore.instancia.precisaRenovar, isFalse);
  });

  test('ItemHistorico identifica APPLE_IAP sem depender de MetodoPagamento', () {
    final item = ItemHistorico.deJson({
      'id': 'h1',
      'valorCentavos': 4990,
      'metodoPagamento': 'APPLE_IAP',
      'status': 'PAGO',
      'meses': 1,
    });

    expect(item.ehApple, isTrue);
    expect(item.metodoPagamento, isNull);
  });

  test('AssinaturaStore.planoAtualChave ignora plano quando vencido (sem acesso)', () {
    AssinaturaStore.instancia.status.value = StatusPagamento.deJson({
      'assinaturaId': 'a2',
      'provedor': 'APPLE',
      'status': 'CANCELADA',
      'temAcesso': false,
      'planoChave': 'PREMIUM',
      'metodoPagamento': 'APPLE_IAP',
    });

    expect(AssinaturaStore.instancia.planoChave, 'PREMIUM');
    expect(AssinaturaStore.instancia.planoAtualChave, isNull);

    AssinaturaStore.instancia.status.value = StatusPagamento.deJson({
      'assinaturaId': 'a2',
      'provedor': 'APPLE',
      'status': 'ATIVA',
      'temAcesso': true,
      'planoChave': 'PREMIUM',
      'metodoPagamento': 'APPLE_IAP',
    });

    expect(AssinaturaStore.instancia.planoAtualChave, 'PREMIUM');
  });
}
