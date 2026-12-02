import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/screens/payment/stripe_web.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/payment/pagamento_service.dart';
import 'package:autex/theme/app_colors.dart';

/// Troca de cartão e de forma de pagamento sem cancelar a assinatura.
///
///   trocar cartão     → SetupIntent confirmado + /trocar-cartao, sem cobrança
///   cartão → boleto/pix → agenda para o próximo ciclo, sem cobrança agora
///   boleto/pix → cartão → SetupIntent confirmado + /trocar-metodo; a primeira
///                       cobrança automática acontece no vencimento
///
/// O backend é a fonte de verdade: depois de qualquer troca o app recarrega
/// o `/status` em vez de deduzir o estado pela resposta.
class TrocaPagamentoFlow {
  TrocaPagamentoFlow._();

  // ─────────────────────────── Regras de exibição ───────────────────────────

  /// Mesmas pré-condições do backend para /trocar-cartao — esconder o botão
  /// evita oferecer algo que vai voltar como erro.
  static bool podeTrocarCartao(StatusPagamento s) =>
      s.status == StatusAssinatura.ativa &&
      s.temAcesso &&
      s.metodoPagamento == MetodoPagamento.cartao &&
      !s.cancelamentoEfetivo &&
      s.planoAgendadoChave == null &&
      !s.trocaMetodoAgendada;

  /// Ativa e em dia, ou boleto/pix ainda pendente (que pode virar cartão).
  static bool podeTrocarMetodo(StatusPagamento s) {
    if (s.planoAgendadoChave != null || s.cancelamentoEfetivo) return false;
    if (s.status == StatusAssinatura.ativa && s.temAcesso) {
      return s.metodoPagamento == MetodoPagamento.cartao ||
          s.metodoPagamento == MetodoPagamento.boleto ||
          s.metodoPagamento == MetodoPagamento.pix;
    }
    return s.status == StatusAssinatura.pendente &&
        (s.metodoPagamento == MetodoPagamento.boleto ||
            s.metodoPagamento == MetodoPagamento.pix);
  }

  /// Mostra "Gerenciar forma de pagamento" mesmo quando nenhuma troca é
  /// possível agora (ex.: troca já agendada): a folha explica o motivo, em
  /// vez de o botão simplesmente sumir.
  static bool podeGerenciar(StatusPagamento s) =>
      !s.isApple &&
      s.metodoPagamento != null &&
      !s.cancelamentoEfetivo &&
      (s.temAcesso || s.status == StatusAssinatura.pendente);

  // ─────────────────────────── Gerenciar (entrada única) ───────────────────────────

  /// Abre as opções de pagamento e executa a escolhida.
  /// Devolve true se algo mudou.
  static Future<bool> gerenciar(
    BuildContext context, {
    required StatusPagamento status,
    String? empresaId,
  }) async {
    final escolha = await _folhaOpcoes(context, status);
    if (escolha == null || !context.mounted) return false;

    return switch (escolha) {
      _Opcao.trocarCartao =>
        trocarCartao(context, status: status, empresaId: empresaId),
      _Opcao.cartao => trocarMetodo(context,
          status: status, destino: MetodoPagamento.cartao, empresaId: empresaId),
      _Opcao.boleto => trocarMetodo(context,
          status: status, destino: MetodoPagamento.boleto, empresaId: empresaId),
      _Opcao.pix => trocarMetodo(context,
          status: status, destino: MetodoPagamento.pix, empresaId: empresaId),
    };
  }

  static Future<_Opcao?> _folhaOpcoes(BuildContext context, StatusPagamento s) {
    final atual = s.metodoPagamento;
    final agendado = s.metodoPagamentoAgendado;
    final noCartao = atual == MetodoPagamento.cartao;
    final venc = _data(s.proximoVencimento);

    // Bloqueio apenas se houver troca de plano agendada ou assinatura vencida
    final String? bloqueio = s.planoAgendadoChave != null
        ? 'Há uma troca de plano agendada. Aguarde ela valer para mudar a forma de pagamento.'
        : !s.temAcesso && s.status != StatusAssinatura.pendente
            ? 'Sua assinatura venceu. Renove para mudar a forma de pagamento.'
            : null;

    final podeCartao = s.trocaMetodoAgendada && noCartao
        ? (bloqueio == null)
        : (noCartao ? podeTrocarCartao(s) : podeTrocarMetodo(s));

    final podeBoleto = agendado != MetodoPagamento.boleto &&
        (bloqueio == null) &&
        (noCartao && podeTrocarMetodo(s));

    final podePix = agendado != MetodoPagamento.pix &&
        (bloqueio == null) &&
        (noCartao && podeTrocarMetodo(s));

    return showModalBottomSheet<_Opcao>(
      context: context,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Forma de pagamento',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary)),
              const SizedBox(height: 4),
              Text(
                s.trocaMetodoAgendada
                    ? 'Atual: ${_descricaoAtual(s)} · a partir de $venc: '
                        '${s.metodoPagamentoAgendado!.label}'
                    : 'Atual: ${_descricaoAtual(s)}',
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              if (bloqueio != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9A825).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline, size: 18, color: Color(0xFFF9A825)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(bloqueio,
                            style: const TextStyle(
                                fontSize: 13, color: AppColors.textPrimary)),
                      ),
                    ],
                  ),
                ),
              ] else if (s.trocaMetodoAgendada) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.primaryRed.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.swap_horiz, size: 18, color: AppColors.primaryRed),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Troca para ${s.metodoPagamentoAgendado!.label} agendada para $venc. Você pode voltar ao cartão ou trocar para outra forma abaixo.',
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _itemOpcao(
                ctx,
                icone: Icons.credit_card,
                titulo: (noCartao && s.trocaMetodoAgendada)
                    ? 'Manter cartão de crédito'
                    : (noCartao ? 'Trocar cartão' : 'Cartão de crédito'),
                subtitulo: (noCartao && s.trocaMetodoAgendada)
                    ? 'Desfaz a troca agendada e mantém a renovação no cartão'
                    : (noCartao
                        ? '${s.cartao?.descricao ?? 'Cartão atual'} · sem cobrança agora'
                        : 'Renovação automática, sem precisar lembrar'),
                habilitado: podeCartao,
                opcao: (noCartao && !s.trocaMetodoAgendada)
                    ? _Opcao.trocarCartao
                    : _Opcao.cartao,
              ),
              _itemOpcao(
                ctx,
                icone: Icons.receipt_long,
                titulo: 'Boleto',
                subtitulo: agendado == MetodoPagamento.boleto
                    ? 'Troca agendada para $venc'
                    : (atual == MetodoPagamento.boleto && !s.trocaMetodoAgendada)
                        ? 'Forma de pagamento atual'
                        : (s.trocaMetodoAgendada
                            ? 'Alterar agendamento para boleto a partir de $venc'
                            : 'Vale a partir de $venc · pago a cada renovação'),
                habilitado: podeBoleto,
                atual: atual == MetodoPagamento.boleto && !s.trocaMetodoAgendada,
                opcao: _Opcao.boleto,
              ),
              _itemOpcao(
                ctx,
                icone: Icons.qr_code,
                titulo: 'Pix',
                subtitulo: agendado == MetodoPagamento.pix
                    ? 'Troca agendada para $venc'
                    : (atual == MetodoPagamento.pix && !s.trocaMetodoAgendada)
                        ? 'Forma de pagamento atual'
                        : (s.trocaMetodoAgendada
                            ? 'Alterar agendamento para PIX a partir de $venc'
                            : 'Vale a partir de $venc · pago a cada renovação'),
                habilitado: podePix,
                atual: atual == MetodoPagamento.pix && !s.trocaMetodoAgendada,
                opcao: _Opcao.pix,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _descricaoAtual(StatusPagamento s) =>
      s.metodoPagamento == MetodoPagamento.cartao && s.cartao != null
          ? s.cartao!.descricao
          : s.metodoPagamento?.label ?? '—';

  static Widget _itemOpcao(
    BuildContext ctx, {
    required IconData icone,
    required String titulo,
    required String subtitulo,
    required bool habilitado,
    required _Opcao? opcao,
    bool atual = false,
  }) {
    final cor = habilitado ? AppColors.primaryRed : AppColors.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: habilitado || atual ? 1 : 0.5,
        child: InkWell(
          onTap: habilitado && opcao != null ? () => Navigator.pop(ctx, opcao) : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(
                color: atual ? AppColors.primaryRed.withValues(alpha: 0.4) : AppColors.divider,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(icone, color: atual ? AppColors.primaryRed : cor),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(titulo,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                      const SizedBox(height: 2),
                      Text(subtitulo,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                if (atual)
                  const Icon(Icons.check_circle, color: AppColors.primaryRed, size: 20)
                else if (habilitado)
                  const Icon(Icons.chevron_right, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─────────────────────────── Trocar cartão ───────────────────────────

  /// Devolve true se o cartão foi substituído.
  static Future<bool> trocarCartao(
    BuildContext context, {
    required StatusPagamento status,
    String? empresaId,
  }) async {
    final token = await AuthStorage.getToken();
    if (!context.mounted || token == null) return false;

    // O SetupIntent tem que estar confirmado ANTES do backend: ele recusa
    // SetupIntent incompleto e o cartão antigo continua valendo.
    final setupIntentId = await _coletarCartao(
      context,
      empresaId: empresaId,
      titulo: 'Novo cartão',
      rodape: 'Nenhuma cobrança será feita agora. As próximas renovações '
          'usarão este cartão.',
    );
    if (setupIntentId == null || !context.mounted) return false;

    _mostrarCarregando(context);
    final res = await PagamentoService.trocarCartao(
      token: token,
      setupIntentId: setupIntentId,
      empresaId: empresaId,
    );
    if (context.mounted) Navigator.pop(context);
    if (!context.mounted) return false;

    if (res['success'] != true) {
      _erro(context, mensagemErro(res, 'Não foi possível trocar o cartão'));
      return false;
    }

    await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
    if (context.mounted) {
      _sucesso(context, 'Cartão atualizado. A próxima cobrança será no novo cartão.');
    }
    return true;
  }

  // ─────────────────────────── Trocar método ───────────────────────────

  /// Devolve true se a troca foi aplicada ou agendada.
  static Future<bool> trocarMetodo(
    BuildContext context, {
    required StatusPagamento status,
    required MetodoPagamento destino,
    String? empresaId,
  }) async {
    final confirmou = await _confirmarTroca(context, status: status, destino: destino);
    if (confirmou != true || !context.mounted) return false;

    final token = await AuthStorage.getToken();
    if (!context.mounted || token == null) return false;

    String? setupIntentId;
    final precisaSetupIntent = destino == MetodoPagamento.cartao &&
        status.metodoPagamento != MetodoPagamento.cartao;

    if (precisaSetupIntent) {
      setupIntentId = await _coletarCartao(
        context,
        empresaId: empresaId,
        titulo: 'Cartão para as renovações',
        rodape: _pendenteParaCartao(status)
            ? 'A cobrança em aberto será cancelada e a assinatura passa para '
                'este cartão.'
            : 'Nenhuma cobrança agora. A primeira cobrança automática '
                'acontece em ${_data(status.proximoVencimento)}.',
      );
      if (setupIntentId == null || !context.mounted) return false;
    }

    _mostrarCarregando(context);
    final res = await PagamentoService.trocarMetodo(
      token: token,
      metodoPagamento: destino.valorApi,
      setupIntentId: setupIntentId,
      empresaId: empresaId,
    );
    if (context.mounted) Navigator.pop(context);
    if (!context.mounted) return false;

    if (res['success'] != true) {
      _erro(context, mensagemErro(res, 'Não foi possível trocar a forma de pagamento'));
      // Ex.: TROCA_PENDENTE / METODO_JA_ATIVO — o estado local estava velho.
      await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
      return false;
    }

    // Boleto pendente → cartão pode gerar cobrança imediata com 3DS.
    final data = (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    final clientSecret = data['clientSecret']?.toString();
    if (data['requerAcao'] == true && clientSecret != null) {
      final ok = await _confirmar3DS(clientSecret);
      if (!context.mounted) return false;
      if (!ok) {
        await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
        if (context.mounted) {
          _erro(context, 'A confirmação do cartão não foi concluída');
        }
        return false;
      }
    }

    await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
    if (!context.mounted) return true;

    final desfezTroca = status.trocaMetodoAgendada && destino == status.metodoPagamento;
    _sucesso(
      context,
      desfezTroca
          ? 'Troca cancelada. Sua assinatura continuará sendo renovada no cartão.'
          : destino == MetodoPagamento.boleto
              ? 'Troca agendada. A partir de ${_data(status.proximoVencimento)} '
                  'a renovação será por boleto.'
              : destino == MetodoPagamento.pix
                  ? 'Troca agendada. A partir de ${_data(status.proximoVencimento)} '
                      'a renovação será por PIX.'
                  : _pendenteParaCartao(status)
                      ? 'Pronto! A cobrança passou para o cartão.'
                      : 'Pronto! A partir de ${_data(status.proximoVencimento)} a '
                          'renovação será automática no cartão.',
    );
    return true;
  }

  static bool _pendenteParaCartao(StatusPagamento s) =>
      s.status == StatusAssinatura.pendente &&
      (s.metodoPagamento == MetodoPagamento.boleto ||
          s.metodoPagamento == MetodoPagamento.pix);

  // ─────────────────────────── Erros do backend ───────────────────────────

  /// Traduz os códigos do backend para algo que o cliente entenda. Sem
  /// código conhecido, usa a mensagem que veio do servidor.
  static String mensagemErro(Map<String, dynamic> res, String padrao) {
    final msg = switch (res['codigo']?.toString()) {
      'SEM_ASSINATURA_ATIVA' => 'Você não tem uma assinatura ativa.',
      'ASSINATURA_VENCIDA' =>
        'Sua assinatura venceu. Renove antes de trocar a forma de pagamento.',
      'TROCA_PENDENTE' =>
        'Já existe uma troca de plano ou de pagamento agendada.',
      'METODO_JA_ATIVO' => 'Essa já é a sua forma de pagamento atual.',
      'METODO_NAO_SUPORTADO' => 'Essa forma de pagamento não está disponível.',
      'CARTAO_NAO_CONFIGURADO' => 'Informe os dados do novo cartão.',
      'SUBSCRIPTION_NAO_CONFIGURADA' =>
        'Sua assinatura não tem cobrança automática no cartão.',
      'PLANO_SEM_PRECO_RECORRENTE' =>
        'Seu plano não aceita cobrança recorrente no cartão no momento.',
      _ => null,
    };
    return msg ?? res['message']?.toString() ?? padrao;
  }

  // ─────────────────────────── Diálogo ───────────────────────────

  static Future<bool?> _confirmarTroca(
    BuildContext context, {
    required StatusPagamento status,
    required MetodoPagamento destino,
  }) {
    final venc = _data(status.proximoVencimento);
    final desfazendo = status.trocaMetodoAgendada && destino == status.metodoPagamento;

    final String texto;
    if (desfazendo) {
      texto = 'Deseja cancelar a troca agendada e manter a renovação automática no seu cartão de crédito atual?';
    } else if (status.trocaMetodoAgendada) {
      texto = 'Deseja alterar o agendamento futuro para ${destino.label}? A partir de $venc a renovação passará a ser por ${destino.label}.';
    } else if (destino == MetodoPagamento.boleto) {
      texto = 'Seu período atual já está pago e continua até $venc. '
          'A partir daí a cobrança automática no cartão é encerrada e a '
          'renovação passa a ser por boleto, que precisa ser pago até o '
          'vencimento para manter o acesso.';
    } else if (destino == MetodoPagamento.pix) {
      texto = 'Seu período atual já está pago e continua até $venc. '
          'A partir daí a cobrança automática no cartão é encerrada e a '
          'renovação passa a ser via PIX, que precisará ser pago até o '
          'vencimento para manter o acesso.';
    } else if (_pendenteParaCartao(status)) {
      texto = 'A cobrança em aberto (${status.metodoPagamento?.label ?? 'pendente'}) '
          'será cancelada e a cobrança passa a ser feita no cartão, com '
          'renovação automática.';
    } else {
      texto = 'Seu período atual continua até $venc. Nenhuma cobrança é feita '
          'agora: a partir dessa data a renovação passa a ser automática '
          'no cartão.';
    }

    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(desfazendo
            ? 'Manter ${destino.label.toLowerCase()}?'
            : 'Mudar para ${destino.label.toLowerCase()}?'),
        content: Text(texto, style: const TextStyle(height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              desfazendo
                  ? 'Manter cartão'
                  : destino == MetodoPagamento.cartao ? 'Continuar' : 'Confirmar troca',
              style: const TextStyle(
                color: AppColors.primaryRed,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────── Coleta do cartão ───────────────────────────

  /// Cria e confirma um SetupIntent. Devolve o id só se a confirmação
  /// concluiu — o backend recusaria um SetupIntent incompleto.
  static Future<String?> _coletarCartao(
    BuildContext context, {
    String? empresaId,
    required String titulo,
    required String rodape,
  }) async {
    final token = await AuthStorage.getToken();
    if (!context.mounted || token == null) return null;

    _mostrarCarregando(context);
    final res = await PagamentoService.criarSetupIntent(
      token: token,
      empresaId: empresaId,
    );
    if (context.mounted) Navigator.pop(context);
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

    FocusManager.instance.primaryFocus?.unfocus();
    return _telaCartao(
      context,
      clientSecret: cs,
      titulo: titulo,
      rodape: rodape,
    );
  }

  static Future<String?> _telaCartao(
    BuildContext context, {
    required String clientSecret,
    required String titulo,
    required String rodape,
  }) async {
    CardFieldInputDetails? card;
    var enviando = false;
    String? erro;

    final setupIntentId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final podeEnviar = (card?.complete ?? false) && !enviando;

          Future<void> confirmar() async {
            setSheet(() {
              enviando = true;
              erro = null;
            });
            try {
              String id;
              if (kIsWeb) {
                // Lança em falha; sucesso significa SetupIntent confirmado.
                await confirmWebSetupIntent(clientSecret: clientSecret);
                id = clientSecret.split('_secret_').first;
              } else {
                final email = await AuthStorage.getUserEmail();
                final nome = await AuthStorage.getUserName();
                final si = await Stripe.instance.confirmSetupIntent(
                  paymentIntentClientSecret: clientSecret,
                  params: PaymentMethodParams.card(
                    paymentMethodData: PaymentMethodData(
                      billingDetails: BillingDetails(
                        name: (nome != null && nome.trim().isNotEmpty) ? nome.trim() : null,
                        email: email,
                      ),
                    ),
                  ),
                );
                if (si.status.toLowerCase() != 'succeeded') {
                  setSheet(() {
                    enviando = false;
                    erro = 'O cartão não foi confirmado. Tente novamente.';
                  });
                  return;
                }
                id = si.id;
              }
              if (ctx.mounted) Navigator.pop(ctx, id);
            } on StripeException catch (e) {
              setSheet(() {
                enviando = false;
                erro = e.error.localizedMessage ?? 'Erro ao processar o cartão';
              });
            } catch (_) {
              setSheet(() {
                enviando = false;
                erro = 'Erro ao processar o cartão. Tente novamente.';
              });
            }
          }

          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 12,
              // Sem isto o teclado cobre o campo de cartão.
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(titulo,
                            style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: AppColors.textSecondary),
                        onPressed: enviando ? null : () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (kIsWeb)
                    WebPaymentElement(
                      clientSecret: clientSecret,
                      onCardChanged: (d) => setSheet(() {
                        card = d;
                        erro = null;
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
                        erro = null;
                      }),
                    ),
                  if (erro != null) ...[
                    const SizedBox(height: 12),
                    Text(erro!,
                        style: const TextStyle(color: AppColors.primaryRed, fontSize: 13)),
                  ],
                  const SizedBox(height: 12),
                  Text(rodape,
                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: podeEnviar ? confirmar : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryRed,
                      disabledBackgroundColor: AppColors.divider,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape:
                          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: enviando
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Text('Salvar cartão',
                            style: TextStyle(
                                color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Seus dados de pagamento são criptografados com segurança pelo Stripe.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    return setupIntentId;
  }

  static Future<bool> _confirmar3DS(String clientSecret) async {
    try {
      if (kIsWeb) {
        await confirmWebPayment(clientSecret: clientSecret);
      } else {
        await Stripe.instance.confirmPayment(paymentIntentClientSecret: clientSecret);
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

  static void _sucesso(BuildContext context, String msg) {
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

/// Escolhas da folha "Forma de pagamento".
enum _Opcao { trocarCartao, cartao, boleto, pix }
