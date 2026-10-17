import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/aguardando_payment_screen.dart';
import 'package:autex/screens/payment/stripe_web.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/payment/pagamento_service.dart';
import 'package:autex/theme/app_colors.dart';

/// Tela de renovação.
///
/// Separada da tela de assinatura de propósito: os dados de cobrança já estão
/// salvos, então pedir CPF e endereço de novo seria atrito puro. Aqui é só
/// escolher o método e confirmar.
///
/// O vencimento é SOMADO ao atual pelo backend — renovar cedo não custa dias.
class RenovacaoScreen extends StatefulWidget {
  const RenovacaoScreen({super.key, this.empresaId});

  final String? empresaId;

  @override
  State<RenovacaoScreen> createState() => _RenovacaoScreenState();
}

class _RenovacaoScreenState extends State<RenovacaoScreen> {
  /// Pix segue fora enquanto a conta Stripe não é habilitada.
  static const _metodosDisponiveis = [
    MetodoPagamento.cartao,
    MetodoPagamento.boleto,
  ];

  MetodoPagamento? _metodo;
  bool _isSubmitting = false;

  String? _clientSecret;
  String? _paymentMethodId;
  String? _setupIntentIdConfirmado;
  CardFieldInputDetails? _card;
  final _nomeCartaoController = TextEditingController();

  @override
  void dispose() {
    _nomeCartaoController.dispose();
    super.dispose();
  }

  void _mostrarErro(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.primaryRed,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _selecionarMetodo(MetodoPagamento m) async {
    setState(() => _metodo = m);
    if (m != MetodoPagamento.cartao || _clientSecret != null) return;

    final token = await AuthStorage.getToken();
    if (!mounted || token == null) return;

    final res = await PagamentoService.criarSetupIntent(
      token: token,
      empresaId: widget.empresaId,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      final data = res['data'] as Map<String, dynamic>;
      final pk = data['publishableKey']?.toString();
      final cs = data['clientSecret']?.toString();
      if (pk == null || cs == null) {
        _mostrarErro('Resposta inválida do servidor de pagamento');
        return;
      }
      Stripe.publishableKey = pk;
      if (!kIsWeb) await Stripe.instance.applySettings();
      setState(() => _clientSecret = cs);
    } else {
      _mostrarErro(res['message']?.toString() ?? 'Erro ao iniciar pagamento');
    }
  }

  Future<void> _confirmar() async {
    if (_metodo == null) {
      _mostrarErro('Selecione a forma de pagamento');
      return;
    }
    if (_metodo == MetodoPagamento.cartao) {
      if (_clientSecret == null) {
        _mostrarErro('Aguarde o campo de cartão carregar');
        return;
      }
      if (!kIsWeb && _nomeCartaoController.text.trim().isEmpty) {
        _mostrarErro('Informe o nome impresso no cartão');
        return;
      }
      if (_paymentMethodId == null && _setupIntentIdConfirmado == null) {
        final ok = await _abrirModalCartao();
        if (!ok || !mounted) return;
      }
    }

    setState(() => _isSubmitting = true);
    await _enviar();
  }

  Future<bool> _abrirModalCartao() async {
    if (_clientSecret == null) {
      _mostrarErro('Aguarde o carregamento do pagamento');
      return false;
    }

    // Libera o foco de qualquer campo Flutter e fecha o teclado antes de abrir a modal
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();

    // Pequena pausa para garantir que o Android IME desconectou do campo do formulário
    await Future.delayed(const Duration(milliseconds: 120));
    if (!mounted) return false;

    CardFieldInputDetails? tempCard = _card;
    var enviando = false;
    String? erroModal;

    final confirmou = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Dados do cartão',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: AppColors.textSecondary),
                      onPressed: enviando ? null : () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (kIsWeb)
                  WebPaymentElement(
                    clientSecret: _clientSecret!,
                    onCardChanged: (d) => setSheet(() {
                      tempCard = d;
                      erroModal = null;
                    }),
                  )
                else
                  CardFormField(
                    countryCode: 'BR',
                    enablePostalCode: false,
                    style: CardFormStyle(
                      borderColor: AppColors.divider,
                      borderRadius: 12,
                      borderWidth: 1,
                      textColor: AppColors.textPrimary,
                      placeholderColor: AppColors.textSecondary,
                      cursorColor: AppColors.primaryRed,
                    ),
                    onCardChanged: (d) => setSheet(() {
                      tempCard = d;
                      erroModal = null;
                    }),
                  ),
              if (erroModal != null) ...[
                const SizedBox(height: 12),
                Text(
                  erroModal!,
                  style: const TextStyle(color: AppColors.primaryRed, fontSize: 13),
                ),
              ],
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: (tempCard?.complete ?? false) && !enviando
                    ? () async {
                        setSheet(() {
                          enviando = true;
                          erroModal = null;
                        });
                        try {
                          if (kIsWeb) {
                            await confirmWebSetupIntent(clientSecret: _clientSecret!);
                            _setupIntentIdConfirmado = _clientSecret!.split('_secret_').first;
                          } else {
                            final email = await AuthStorage.getUserEmail();
                            final si = await Stripe.instance.confirmSetupIntent(
                              paymentIntentClientSecret: _clientSecret!,
                              params: PaymentMethodParams.card(
                                paymentMethodData: PaymentMethodData(
                                  billingDetails: BillingDetails(
                                    name: _nomeCartaoController.text.trim(),
                                    email: email,
                                  ),
                                ),
                              ),
                            );
                            _paymentMethodId = si.paymentMethodId;
                            _setupIntentIdConfirmado = si.id;
                          }
                          _card = tempCard;
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } on StripeException catch (e) {
                          setSheet(() {
                            enviando = false;
                            erroModal = e.error.localizedMessage ?? 'Erro ao processar o cartão';
                          });
                        } catch (e) {
                          setSheet(() {
                            enviando = false;
                            erroModal = 'Erro ao processar o cartão. Tente novamente.';
                          });
                        }
                      }
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryRed,
                  disabledBackgroundColor: AppColors.divider,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: enviando
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Text(
                        'Salvar e continuar',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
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
      ),
    ),
  );

    if (confirmou == true) {
      setState(() {});
      return true;
    }
    return false;
  }

  Future<void> _enviar() async {
    final token = await AuthStorage.getToken();
    if (!mounted || token == null) return;

    final res = await PagamentoService.renovar(
      token: token,
      metodoPagamento: _metodo!.valorApi,
      paymentMethodId: _paymentMethodId,
      setupIntentId: _setupIntentIdConfirmado,
      empresaId: widget.empresaId,
    );
    if (!mounted) return;

    if (res['success'] != true) {
      setState(() => _isSubmitting = false);

      // O backend recusa renovação manual de cartão recorrente: ele já
      // renova sozinho, e cobrar de novo duplicaria o período.
      if (res['codigo'] == 'RENOVACAO_AUTOMATICA') {
        _mostrarErro('Sua assinatura já renova automaticamente no cartão');
        Navigator.pop(context);
        return;
      }

      if (res['codigo'] == 'RENOVACAO_EM_ABERTO') {
        _mostrarErro(
          res['message']?.toString() ?? 'Você já tem uma renovação em aberto',
        );
        Navigator.pop(context);
        return;
      }

      _mostrarErro(res['message']?.toString() ?? 'Não foi possível renovar');
      return;
    }

    final r = res['resultado'] as ResultadoAssinatura;

    // Cartão sem 3DS confirma na hora.
    if (r.liberado || (!r.precisaConfirmarCartao && !r.aguardandoPagamento)) {
      await AssinaturaStore.instancia.recarregar(empresaId: widget.empresaId);
      if (!mounted) return;
      Navigator.pop(context, true);
      return;
    }

    if (r.precisaConfirmarCartao) {
      await _confirmar3DS(r);
      return;
    }

    // Boleto: mostra o documento e volta quando compensar.
    setState(() => _isSubmitting = false);
    final liberou = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AguardandoPagamentoScreen(
          resultado: r,
          empresaId: widget.empresaId,
        ),
      ),
    );
    if (!mounted) return;
    if (liberou == true) {
      await AssinaturaStore.instancia.recarregar(empresaId: widget.empresaId);
      if (mounted) Navigator.pop(context, true);
    }
  }

  Future<void> _confirmar3DS(ResultadoAssinatura r) async {
    try {
      if (kIsWeb) {
        await confirmWebPayment(clientSecret: r.clientSecret!);
      } else {
        await Stripe.instance.confirmPayment(
          paymentIntentClientSecret: r.clientSecret!,
        );
      }
      if (!mounted) return;
      await AssinaturaStore.instancia.recarregar(empresaId: widget.empresaId);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _mostrarErro('Não foi possível confirmar o cartão: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AssinaturaStore.instancia;
    final venc = store.atual?.proximoVencimento;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Renovar assinatura')),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (venc != null) _buildResumo(venc),
                const SizedBox(height: 24),
                const Text(
                  'Forma de pagamento',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: _metodosDisponiveis.map(_buildCardMetodo).toList(),
                ),
                const SizedBox(height: 16),
                if (_metodo == MetodoPagamento.cartao) _buildCartaoForm(),
                const SizedBox(height: 32),
                ElevatedButton(
                  onPressed: _isSubmitting ? null : _confirmar,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryRed,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text(
                          'Renovar',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResumo(DateTime venc) {
    final dias = venc.difference(DateTime.now()).inDays;
    final d = venc.day.toString().padLeft(2, '0');
    final m = venc.month.toString().padLeft(2, '0');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primaryRed.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primaryRed.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            dias <= 0
                ? 'Sua assinatura venceu em $d/$m'
                : 'Sua assinatura vence em $d/$m',
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: AppColors.primaryRed,
            ),
          ),
          const SizedBox(height: 6),
          // Tirar o medo de renovar cedo: os dias restantes não somem.
          const Text(
            'O novo período é somado ao atual — você não perde os dias '
            'que já pagou.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildCardMetodo(MetodoPagamento m) {
    final sel = _metodo == m;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: InkWell(
          onTap: _isSubmitting ? null : () => _selecionarMetodo(m),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(
              color: sel ? AppColors.primaryRed.withValues(alpha: 0.1) : null,
              border: Border.all(
                color: sel ? AppColors.primaryRed : AppColors.divider,
                width: sel ? 2 : 1,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                Icon(
                  m.icone,
                  color: sel ? AppColors.primaryRed : AppColors.textSecondary,
                ),
                const SizedBox(height: 8),
                Text(
                  m.label,
                  style: TextStyle(
                    color: sel ? AppColors.primaryRed : AppColors.textSecondary,
                    fontWeight: sel ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCartaoForm() {
    if (_clientSecret == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primaryRed),
        ),
      );
    }
    final cartaoConfirmado = _setupIntentIdConfirmado != null || _paymentMethodId != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!kIsWeb) ...[
          TextField(
            controller: _nomeCartaoController,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _abrirModalCartao(),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Nome impresso no cartão',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (!cartaoConfirmado)
          InkWell(
            onTap: _isSubmitting ? null : _abrirModalCartao,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.divider),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                children: [
                  Icon(Icons.credit_card, color: AppColors.primaryRed),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Dados do cartão',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Número, validade e CVC',
                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: AppColors.textSecondary),
                ],
              ),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.primaryRed.withValues(alpha: 0.05),
              border: Border.all(color: AppColors.primaryRed.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Cartão validado',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        _card != null && (_card?.last4?.isNotEmpty ?? false)
                            ? '${_card?.brand ?? "Cartão"} final ${_card?.last4}'
                            : 'Dados salvos com segurança',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _isSubmitting ? null : _abrirModalCartao,
                  child: const Text('Alterar', style: TextStyle(color: AppColors.primaryRed)),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        const Text(
          'Seus dados de pagamento são processados com segurança pelo Stripe.',
          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}
