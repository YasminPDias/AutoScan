import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:autex/models/plano_model.dart';
import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/models/resultado_troca.dart';
import 'package:autex/screens/payment/aguardando_payment_screen.dart';
import 'package:autex/screens/payment/stripe_web.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/services/payment/apple_iap_service.dart';
import 'package:autex/services/payment/pagamento_service.dart';
import 'package:autex/theme/app_colors.dart';

/// Orquestra a troca de plano a partir de qualquer tela.
///
/// Fica separado da tela de planos porque o fluxo tem quatro caminhos e
/// enterrá-los num `_assinar()` deixaria a tela ilegível:
///
///   downgrade            → confirma e pronto, nada a pagar
///   upgrade no cartão    → o backend cobra a diferença na subscription
///   upgrade no avulso    → escolhe método, gera cobrança da diferença
///   upgrade com 3DS      → confirma a autenticação antes de valer
class TrocaPlanoFlow {
  TrocaPlanoFlow._();

  /// Devolve true se a troca foi concluída ou agendada.
  static Future<bool> iniciar(
    BuildContext context, {
    required PlanoModel destino,
    required PlanoModel atual,
    String? empresaId,
    ProductDetails? produtoDestinoApple,
  }) async {
    final store = AssinaturaStore.instancia;

    // Funcionários não podem trocar o plano da empresa (Seção 3.1)
    final role = await AuthStorage.getUserRole();
    if (!context.mounted) return false;
    final isFuncionario = role?.toUpperCase() == 'FUNCIONARIO_EMPRESA' || !store.podeGerenciar;
    if (store.daEmpresa && isFuncionario) {
      _erro(context, 'Apenas o administrador da empresa pode gerenciar ou trocar o plano.');
      return false;
    }

    final s = store.atual;
    if (s != null && s.isApple && !AppleIapService.suportado) {
      await _mostrarGerenciadoApple(context);
      return false;
    }

    if (AppleIapService.suportado) {
      if (s != null && !s.isApple) {
        _erro(context, 'Sua assinatura atual não é gerenciada pela Apple.');
        return false;
      }
      return _iniciarApple(
        context,
        destino: destino,
        atual: atual,
        vencimento: s?.proximoVencimento,
        produtoDestinoApple: produtoDestinoApple,
      );
    }

    final resolvedEmpresaId = empresaId ??
        (store.daEmpresa ? (store.atual?.empresaId ?? await AuthStorage.getEmpresaId()) : null);
    if (!context.mounted) return false;

    final venc = store.atual?.proximoVencimento;
    final ehUpgrade = destino.precoMensal > atual.precoMensal;

    final confirmou = await _confirmar(
      context,
      destino: destino,
      atual: atual,
      vencimento: venc,
      ehUpgrade: ehUpgrade,
    );
    if (confirmou != true || !context.mounted) return false;

    // Upgrade sem subscription precisa de método de pagamento para a
    // diferença. Com subscription o backend usa o cartão já cadastrado.
    final temSubscription = store.atual?.metodoPagamento == MetodoPagamento.cartao &&
        !(store.atual?.cancelamentoAgendado ?? false);

    String? metodo;
    if (ehUpgrade && !temSubscription) {
      metodo = await _escolherMetodo(context);
      if (metodo == null || !context.mounted) return false;
    }

    return _executar(
      context,
      destino: destino,
      metodoPagamento: metodo,
      empresaId: resolvedEmpresaId,
    );
  }

  static Future<void> _mostrarGerenciadoApple(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Assinatura gerenciada pela Apple'),
        content: const Text(
          'Sua assinatura foi feita na App Store e deve ser alterada ou cancelada diretamente pela sua conta Apple.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _abrirAssinaturasApple(context);
            },
            child: const Text('Gerenciar na Apple',
                style: TextStyle(
                    color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  static Future<void> _abrirAssinaturasApple(BuildContext context) async {
    final uri = Uri.parse(AppleIapService.urlGerenciarAssinaturaApple);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      return;
    }
    if (context.mounted) {
      _erro(context, 'Não foi possível abrir o gerenciamento de assinaturas da Apple.');
    }
  }

  static Future<bool> _iniciarApple(
    BuildContext context, {
    required PlanoModel destino,
    required PlanoModel atual,
    required DateTime? vencimento,
    ProductDetails? produtoDestinoApple,
  }) async {
    if (destino.isFree) {
      final irParaApple = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cancelar assinatura na Apple?'),
          content: Text(
            'Para voltar ao plano Free, cancele sua assinatura nos Ajustes da Apple. '
            'Você mantém o acesso ao ${atual.nome} até ${_data(vencimento)}.',
            style: const TextStyle(height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Voltar',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Gerenciar na Apple',
                  style: TextStyle(
                      color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
      if (irParaApple == true && context.mounted) {
        await _abrirAssinaturasApple(context);
      }
      return false;
    }

    var produto = produtoDestinoApple;
    if (produto == null) {
      final produtos = await AppleIapService.instancia.carregarProdutos();
      if (!context.mounted) return false;
      final productId = AppleIapService.instancia.productIdParaPlano(destino);
      produto = productId != null ? produtos[productId] : null;
    }
    if (produto == null) {
      _erro(context, 'Plano indisponível na App Store no momento.');
      return false;
    }

    final ehUpgrade = destino.precoMensal > atual.precoMensal;
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Mudar para ${destino.nome}?'),
        content: Text(
          ehUpgrade
              ? 'O upgrade pela App Store vale assim que a compra for confirmada (${produto!.price}/mês).'
              : 'Você continua no ${atual.nome} até ${_data(vencimento)}. '
                  'A mudança para ${destino.nome} (${produto!.price}/mês) passa a valer na próxima renovação.',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continuar',
                style: TextStyle(
                    color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (confirmou != true || !context.mounted) return false;

    final completer = Completer<ResultadoIap>();
    final sub = AppleIapService.instancia.eventos.listen((evento) {
      if (evento.evento != EventoIap.processando && !completer.isCompleted) {
        completer.complete(evento);
      }
    });

    _mostrarCarregando(context);
    try {
      // Sem empresaId na troca de plano (inclui EMPRESARIAL -> PRO/PREMIUM).
      final erroImediato = await AppleIapService.instancia.comprar(produto);
      if (erroImediato != null) {
        if (context.mounted) Navigator.pop(context);
        if (context.mounted) {
          _erro(
            context,
            erroImediato.mensagem ?? 'Não foi possível iniciar a mudança de plano.',
          );
        }
        return false;
      }

      final resultado = await completer.future;
      if (context.mounted) Navigator.pop(context);
      if (!context.mounted) return false;

      switch (resultado.evento) {
        case EventoIap.ativado:
          final agendado =
              AssinaturaStore.instancia.atual?.planoAgendadoChave != null;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                agendado
                    ? 'Solicitação registrada. A mudança vale na próxima renovação.'
                    : 'Pronto! Sua assinatura foi atualizada.',
              ),
              backgroundColor: const Color(0xFF2E7D32),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return true;
        case EventoIap.inativo:
        case EventoIap.nadaARestaurar:
          return true;
        case EventoIap.cancelado:
          return false;
        case EventoIap.aguardandoAprovacao:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Compra aguardando aprovação do responsável.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return false;
        case EventoIap.erro:
          _erro(
            context,
            resultado.mensagem ?? 'Não foi possível alterar o plano.',
          );
          return false;
        case EventoIap.processando:
          return false;
      }
    } finally {
      await sub.cancel();
    }
  }


  // ─────────────────────────── Diálogos ───────────────────────────

  static Future<bool?> _confirmar(
    BuildContext context, {
    required PlanoModel destino,
    required PlanoModel atual,
    required DateTime? vencimento,
    required bool ehUpgrade,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(destino.isFree ? 'Mudar para o plano Free?' : 'Mudar para ${destino.nome}?'),
        content: Text(
          ehUpgrade
              // Explicita a proração: sem isto o cliente acha que vai pagar
              // o valor cheio de novo e desiste.
              ? 'A mudança vale assim que o pagamento for confirmado. '
                  'Você paga apenas a diferença proporcional aos dias que '
                  'faltam no período atual.'
              // Explicita que não perde o que pagou — sem isto o cliente
              // acha que está abrindo mão do período restante.
              : destino.isFree
                  ? 'Você mantém o acesso pago ao ${atual.nome} até ${_data(vencimento)}. '
                      'A partir dessa data, sua assinatura não será renovada e sua conta passará para o plano Free'
                      '${atual.isEmpresarial ? ' (a empresa e funcionários serão desativados, e seus diagnósticos continuarão preservados).' : ' (seus diagnósticos continuam preservados).'}'
                  : 'Você continua no ${atual.nome} até ${_data(vencimento)}. '
                      'A partir daí sua assinatura passa a ser ${destino.nome} por ${destino.precoTexto}/mês.',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              ehUpgrade ? 'Continuar' : (destino.isFree ? 'Confirmar mudança para Free' : 'Confirmar mudança'),
              style: const TextStyle(
                  color: AppColors.primaryRed, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  /// Pix segue fora enquanto a conta Stripe não é habilitada.
  static Future<String?> _escolherMetodo(BuildContext context) {
    return showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('Como pagar a diferença?',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary)),
            ),
            ListTile(
              leading: const Icon(Icons.credit_card, color: AppColors.primaryRed),
              title: const Text('Cartão'),
              subtitle: const Text('Liberação imediata'),
              onTap: () => Navigator.pop(ctx, 'CARTAO'),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code, color: AppColors.primaryRed),
              title: const Text('PIX'),
              subtitle: const Text('Liberação imediata'),
              onTap: () => Navigator.pop(ctx, 'PIX'),
            ),
            ListTile(
              leading: const Icon(Icons.receipt_long, color: AppColors.primaryRed),
              title: const Text('Boleto'),
              subtitle: const Text('Libera após a compensação'),
              onTap: () => Navigator.pop(ctx, 'BOLETO'),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────── Execução ───────────────────────────

  static Future<bool> _executar(
    BuildContext context, {
    required PlanoModel destino,
    String? metodoPagamento,
    String? empresaId,
  }) async {
    final token = await AuthStorage.getToken();
    if (!context.mounted || token == null) return false;

    // Upgrade no cartão avulso: precisa coletar o cartão antes, porque não há
    // payment method salvo para cobrar a diferença.
    String? setupIntentId;
    if (metodoPagamento == 'CARTAO') {
      setupIntentId = await _coletarCartao(context, empresaId: empresaId);
      if (setupIntentId == null || !context.mounted) return false;
    }

    _mostrarCarregando(context);

    final res = await PagamentoService.trocarPlano(
      token: token,
      planoId: destino.id,
      metodoPagamento: metodoPagamento,
      setupIntentId: setupIntentId,
      empresaId: empresaId,
    );

    if (context.mounted) Navigator.pop(context); // fecha o carregando
    if (!context.mounted) return false;

    if (res['success'] != true) {
      final codigo = res['codigo']?.toString();
      if (codigo == 'PLANO_NAO_EMPRESARIAL') {
        await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
        if (!context.mounted) return false;
        _erro(context, 'Este plano não está disponível para empresas. Status atualizado.');
        return false;
      }
      if (codigo == 'TROCA_PENDENTE') {
        await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
        if (!context.mounted) return false;
        _erro(context, 'Já existe uma alteração de plano agendada.');
        return false;
      }
      _erro(context, res['message']?.toString() ?? 'Não foi possível trocar de plano');
      return false;
    }

    final troca = res['troca'] as ResultadoTroca;

    // 3DS na fatura de proração.
    if (troca.requerAcao && troca.clientSecret != null) {
      final ok = await _confirmar3DS(context, troca.clientSecret!);
      if (!context.mounted) return false;
      if (!ok) {
        _erro(context, 'A confirmação do cartão não foi concluída');
        return false;
      }
    }

    // Boleto/Pix da diferença: mostra o documento e espera compensar.
    if (troca.aguardandoPagamento) {
      final liberou = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => AguardandoPagamentoScreen(
            resultado: ResultadoAssinatura(
              assinaturaId: '',
              status: StatusAssinatura.pendente,
              metodoPagamento: MetodoPagamentoX.deApi(metodoPagamento),
              boleto: troca.boleto,
              pix: troca.pix,
            ),
            empresaId: empresaId,
          ),
        ),
      );
      if (!context.mounted) return false;
      await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
      return liberou == true;
    }

    await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
    if (!context.mounted) return true;

    _sucesso(context, troca);
    return true;
  }

  /// Coleta o cartão via SetupIntent para o upgrade avulso.
  static Future<String?> _coletarCartao(
    BuildContext context, {
    String? empresaId,
  }) async {
    final token = await AuthStorage.getToken();
    if (!context.mounted || token == null) return null;

    final res = await PagamentoService.criarSetupIntent(
      token: token,
      empresaId: empresaId,
    );
    if (!context.mounted) return null;

    if (res['success'] != true) {
      _erro(context, res['message']?.toString() ?? 'Erro ao iniciar pagamento');
      return null;
    }

    final data = res['data'] as Map<String, dynamic>;
    final pk = data['publishableKey']?.toString();
    final cs = data['clientSecret']?.toString();
    if (pk == null || cs == null) {
      _erro(context, 'Resposta inválida do servidor de pagamento');
      return null;
    }

    Stripe.publishableKey = pk;
    if (!kIsWeb) await Stripe.instance.applySettings();
    if (!context.mounted) return null;

    final confirmou = await _telaCartao(context, clientSecret: cs);
    return confirmou ? cs.split('_secret_').first : null;
  }

  static Future<bool> _telaCartao(
    BuildContext context, {
    required String clientSecret,
  }) async {
    CardFieldInputDetails? card;
    var enviando = false;
    String? erroModal;

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            // Sem isto o teclado cobre o campo de cartão.
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Dados do cartão',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary)),
              const SizedBox(height: 16),
              if (kIsWeb)
                WebPaymentElement(
                  clientSecret: clientSecret,
                  onCardChanged: (d) => setSheet(() {
                    card = d;
                    erroModal = null;
                  }),
                )
              else
                CardFormField(
                  countryCode: 'BR',
                  enablePostalCode: false,
                  style: CardFormStyle(
                    backgroundColor: Colors.white,
                    borderColor: AppColors.divider,
                    borderRadius: 12,
                    borderWidth: 1,
                    textColor: AppColors.textPrimary,
                    placeholderColor: AppColors.textSecondary,
                    cursorColor: AppColors.primaryRed,
                  ),
                  onCardChanged: (d) => setSheet(() {
                    card = d;
                    erroModal = null;
                  }),
                ),
              if (erroModal != null) ...[
                const SizedBox(height: 12),
                Text(
                  erroModal!,
                  style: const TextStyle(
                    color: AppColors.primaryRed,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: (card?.complete ?? false) && !enviando
                    ? () async {
                        setSheet(() {
                          enviando = true;
                          erroModal = null;
                        });
                        try {
                          if (kIsWeb) {
                            await confirmWebSetupIntent(clientSecret: clientSecret);
                          } else {
                            await Stripe.instance.confirmSetupIntent(
                              paymentIntentClientSecret: clientSecret,
                              params: const PaymentMethodParams.card(
                                paymentMethodData: PaymentMethodData(),
                              ),
                            );
                          }
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } on StripeException catch (e) {
                          setSheet(() {
                            enviando = false;
                            erroModal = e.error.localizedMessage ??
                                'Não foi possível validar o cartão. Verifique os dados.';
                          });
                        } catch (_) {
                          setSheet(() {
                            enviando = false;
                            erroModal =
                                'Não foi possível processar o cartão. Tente novamente.';
                          });
                        }
                      }
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryRed,
                  disabledBackgroundColor: AppColors.divider,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape:
                      RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: enviando
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Text('Continuar',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );

    return ok == true;
  }

  static Future<bool> _confirmar3DS(BuildContext context, String clientSecret) async {
    try {
      if (kIsWeb) {
        await confirmWebPayment(clientSecret: clientSecret);
      } else {
        await Stripe.instance.confirmPayment(
          paymentIntentClientSecret: clientSecret,
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  // ─────────────────────────── Feedback ───────────────────────────

  static void _mostrarCarregando(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: AppColors.primaryRed),
      ),
    );
  }

  static void _sucesso(BuildContext context, ResultadoTroca troca) {
    final ehFree = troca.planoDestino.toUpperCase() == 'FREE';
    final msg = troca.tipo == TipoTroca.upgrade
        ? 'Pronto! Você já está no ${troca.planoDestino}.'
        : (ehFree
            ? 'Cancelamento agendado. Você mantém o acesso atual até ${_data(troca.vigenteEm)}, passando então para o plano Free.'
            : 'Mudança agendada. Você passa para ${troca.planoDestino} em ${_data(troca.vigenteEm)}.');

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: const Color(0xFF2E7D32),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
  }

  static void _erro(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: AppColors.primaryRed,
      behavior: SnackBarBehavior.floating,
    ));
  }

  static String _data(DateTime? d) {
    if (d == null) return 'o vencimento';
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}
