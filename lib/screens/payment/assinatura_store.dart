import 'package:flutter/foundation.dart';

import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/payment/pagamento_service.dart';

/// Estado global da assinatura do usuário.
///
/// Singleton com ValueNotifier em vez de um pacote de state management: o app
/// não usa nenhum hoje, e uma dependência nova para um único estado não se
/// paga. Qualquer tela escuta com ValueListenableBuilder.
///
/// Carregado no login e no boot; recarregado depois de pagar.
class AssinaturaStore {
  AssinaturaStore._();
  static final instancia = AssinaturaStore._();

  final ValueNotifier<StatusPagamento?> status = ValueNotifier(null);
  final ValueNotifier<bool> carregando = ValueNotifier(false);

  StatusPagamento? get atual => status.value;

  bool get temAcesso => status.value?.temAcesso ?? false;
  String? get planoChave => status.value?.planoChave;


  bool get daEmpresa => status.value?.origem == 'EMPRESA';
  bool get podeGerenciar => status.value?.podeGerenciar ?? true;
  String? get empresaIdDaAssinatura => status.value?.empresaId;

  /// Dias até o vencimento. Negativo se já venceu, null se não há assinatura.
  int? get diasParaVencer {
    final v = status.value?.proximoVencimento;
    if (v == null) return null;
    return v.difference(DateTime.now()).inDays;
  }

  /// Mostra o aviso de renovação.
  ///
  /// Só para quem NÃO renova sozinho: cartão recorrente se vira, e avisar
  /// nesse caso só gera confusão ("preciso fazer algo?" — não precisa).
  /// Considera a troca agendada de método: quem vai para o boleto precisa
  /// renovar mesmo estando no cartão hoje.
  bool get precisaRenovar {
    final s = status.value;
    if (s == null || !s.temAcesso) return false;
    if (s.planoChave == 'FREE') return false;
    if (s.renovaAutomaticamente) return false;
    final dias = diasParaVencer;
    return dias != null && dias <= 7;
  }

  Future<void> carregar({String? empresaId}) async {
    final token = await AuthStorage.getToken();
    if (token == null) {
      limpar();
      return;
    }

    carregando.value = true;
    try {
      final res = await PagamentoService.consultarStatus(
        token: token,
        empresaId: empresaId,
      );
      if (res['success'] == true) {
        final s = res['status'] as StatusPagamento;
        status.value = s;

        // Se a chamada foi pessoal (sem empresaId) e detectou a conversão para CLIENTE
        // enquanto o usuário ainda tinha role antiga no JWT, executa a sequência da seção 7
        if (empresaId == null) {
          final role = await AuthStorage.getUserRole();
          if (role != 'CLIENTE' && s.origem == 'PESSOAL' && s.planoAgendadoChave == null) {
            await executarTransicaoParaCliente();
          }
        }
      } else {
        // Falha de rede não deve derrubar o app inteiro — o guard do backend
        // continua sendo a fonte de verdade sobre acesso.
        status.value = null;
      }
    } finally {
      carregando.value = false;
    }
  }

  /// Executa a sequência obrigatória de atualização após efetivação do downgrade (Seção 7):
  /// 1. POST /auth/refresh
  /// 2. Salvar o token retornado
  /// 3. GET /auth/me usando somente o token novo
  /// 4. Atualizar o armazenamento local
  /// 5. Limpar o empresaId ativo do contexto do usuário
  /// 6. GET /pagamentos/status sem empresaId
  /// 7. Recarregar menus, permissões e tela de diagnósticos
  Future<void> executarTransicaoParaCliente() async {
    final ok = await AuthStorage.atualizarUsuarioDoServidor();
    if (!ok) return;

    await AuthStorage.limparContextoEmpresarial();

    final token = await AuthStorage.getToken();
    if (token != null) {
      final res = await PagamentoService.consultarStatus(token: token);
      if (res['success'] == true) {
        status.value = res['status'] as StatusPagamento;
      }
    }
  }

  /// Chamado ao voltar do background, abrir a Home ou voltar de pagamento (Seção 5).
  Future<void> verificarStatusAcompanhamento() async {
    final token = await AuthStorage.getToken();
    if (token == null) return;

    final empId = await AuthStorage.getEmpresaId();
    final role = await AuthStorage.getUserRole();

    // Se o usuário era ADMIN_EMPRESA ou tem empresa vinculada com agendamento
    if (empId != null && (role == 'ADMIN_EMPRESA' || role == 'EMPRESA_ADMIN')) {
      final resEmpresa = await PagamentoService.consultarStatus(
        token: token,
        empresaId: empId,
      );

      // Também consulta a visão do próprio usuário sem empresaId
      final resPessoal = await PagamentoService.consultarStatus(
        token: token,
      );

      if (resPessoal['success'] == true) {
        final sp = resPessoal['status'] as StatusPagamento;
        // Detecta efetivação simultânea: funcao=CLIENTE / origem=PESSOAL / planoAgendadoChave=null
        if (sp.origem == 'PESSOAL' && sp.planoAgendadoChave == null) {
          await executarTransicaoParaCliente();
          return;
        }
      }

      if (resEmpresa['success'] == true) {
        status.value = resEmpresa['status'] as StatusPagamento;
      }
    } else {
      await carregar();
    }
  }

  /// Chamar depois de pagar: o webhook pode levar segundos, então vale
  /// recarregar em vez de confiar no estado antigo.
  Future<void> recarregar({String? empresaId}) => carregar(empresaId: empresaId);

  void limpar() {
    status.value = null;
  }
}