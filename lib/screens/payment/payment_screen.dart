import 'package:autex/models/plano_preco.dart';
import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/aguardando_payment_screen.dart';
import 'package:autex/screens/plans/beneficios_plano.dart';
import 'package:autex/screens/payment/stripe_web.dart';
import 'package:autex/services/empresa/plano_service.dart';
import 'package:autex/services/payment/cobranca_utils.dart';
import 'package:autex/services/payment/pagamento_service.dart';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/widgets/etapas_assinatura.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import '../../theme/app_colors.dart';
import '../../services/auth_storage.dart';
import '../../models/plano_model.dart';

enum _EscolhaPendente { voltar, ver, trocar }

class PaymentScreen extends StatefulWidget {
  const PaymentScreen({super.key});
  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  /// Métodos de pagamento disponíveis obtidos dinamicamente de /pagamentos/precos (Seção 14.2)
  List<MetodoPagamento> _metodosDisponiveis = [
    MetodoPagamento.cartao,
    MetodoPagamento.pix,
    MetodoPagamento.boleto,
  ];

  static const _intervalo = 'MENSAL';

  String? _planoId;
  String? _planoNome;
  String? _empresaId;
  PlanoModel? _plano;
  PlanoPreco? _planoPreco;
  bool _argsLidos = false;

  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  final _formKey = GlobalKey<FormState>();
  final _cpfController = TextEditingController();
  final _telefoneController = TextEditingController();
  final _cepController = TextEditingController();
  final _logradouroController = TextEditingController();
  final _numeroController = TextEditingController();
  final _complementoController = TextEditingController();
  final _bairroController = TextEditingController();
  final _cidadeController = TextEditingController();
  final _estadoController = TextEditingController();
  bool _buscandoCep = false;

  /// true quando o endereço veio pré-preenchido da etapa da empresa.
  /// Nesse caso mostramos um resumo com "Alterar" em vez de 7 campos.
  bool _enderecoPreenchido = false;
  bool _editandoEndereco = false;

  MetodoPagamento? _metodoPagamento;
  String? _clientSecret;
  String? _paymentMethodId;
  String? _setupIntentIdConfirmado;
  CardFieldInputDetails? _card;
  final _nomeCartaoController = TextEditingController();
  final _nomeFocusNode = FocusNode();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsLidos) return;
    _argsLidos = true;

    if (kIsWeb) {
      final query = Uri.base.queryParameters;
      if (query.containsKey('setup_intent') && query.containsKey('redirect_status')) {
        _retomarAposRedirect(query);
        return;
      }
    }

    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    _planoId = args?['planoId']?.toString();
    _planoNome = args?['planoNome']?.toString();
    _empresaId = args?['empresaId']?.toString();
    _preencherCobranca(args);
    _iniciar();
  }

  /// Pré-preenche telefone e endereço vindos da etapa da empresa.
  void _preencherCobranca(Map<String, dynamic>? args) {
    final tel = args?['telefone']?.toString();
    if (tel != null && tel.isNotEmpty) _telefoneController.text = _formatarTelefone(tel);

    if (_empresaId == null) {
      final doc = args?['cpf']?.toString() ?? args?['documento']?.toString();
      if (doc != null && doc.isNotEmpty) {
        final limpo = doc.replaceAll(RegExp(r'\D'), '');
        if (limpo.length == 11) {
          _cpfController.text = _formatarCpf(limpo);
        }
      }
    }

    final e = args?['endereco'] as Map<String, dynamic>?;
    if (e == null) return;
    final cep = e['cep']?.toString() ?? '';
    if (cep.length == 8) _cepController.text = '${cep.substring(0, 5)}-${cep.substring(5)}';
    _logradouroController.text = e['logradouro']?.toString() ?? '';
    _numeroController.text = e['numero']?.toString() ?? '';
    _complementoController.text = e['complemento']?.toString() ?? '';
    _bairroController.text = e['bairro']?.toString() ?? '';
    _cidadeController.text = e['cidade']?.toString() ?? '';
    _estadoController.text = e['estado']?.toString() ?? '';

    // Só mostra o resumo se tudo que é obrigatório veio preenchido.
    _enderecoPreenchido = _enderecoValido;
  }

  bool get _enderecoValido =>
      _telefoneController.text.replaceAll(RegExp(r'\D'), '').length >= 10 &&
      _cepController.text.replaceAll(RegExp(r'\D'), '').length == 8 &&
      _logradouroController.text.trim().isNotEmpty &&
      _numeroController.text.trim().isNotEmpty &&
      _bairroController.text.trim().isNotEmpty &&
      _cidadeController.text.trim().isNotEmpty &&
      _estadoController.text.trim().length == 2;

  String _formatarTelefone(String d) {
    if (d.length == 11) return '(${d.substring(0, 2)}) ${d.substring(2, 7)}-${d.substring(7)}';
    if (d.length == 10) return '(${d.substring(0, 2)}) ${d.substring(2, 6)}-${d.substring(6)}';
    return d;
  }

  String _formatarCpf(String d) {
    if (d.length != 11) return d;
    return '${d.substring(0, 3)}.${d.substring(3, 6)}.${d.substring(6, 9)}-${d.substring(9)}';
  }

  Future<void> _iniciar() async {
    if (_planoId == null) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Plano não informado. Volte e selecione um plano.';
      });
      return;
    }
    final token = await AuthStorage.getToken();
    if (!mounted) return;
    if (token == null) {
      Navigator.pushReplacementNamed(context, '/login');
      return;
    }

    final erro = await _carregarPlano();
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _errorMessage = erro;
    });
  }

  /// Carrega o plano e aplica as travas de consistência.
  /// Devolve uma mensagem de erro, ou null se pode seguir.
  Future<String?> _carregarPlano() async {
    try {
      final result = await PlanoService.listarTodos();
      if (result['success'] != true) {
        return 'Não foi possível carregar o plano. Verifique sua conexão.';
      }
      final planos = result['data'] as List<PlanoModel>;
      _plano = planos.where((p) => p.id == _planoId).firstOrNull;
    } catch (_) {
      return 'Não foi possível carregar o plano. Verifique sua conexão.';
    }

    if (_plano == null) return 'Plano não encontrado. Volte e selecione novamente.';

    // 14.2: Carrega /pagamentos/precos para obter metodosDisponiveis e valorCentavos
    try {
      final token = await AuthStorage.getToken();
      final precosResult = await PagamentoService.listarPrecos(token: token);
      if (precosResult['success'] == true && precosResult['data'] is List<PlanoPreco>) {
        final precos = precosResult['data'] as List<PlanoPreco>;
        final preco = precos
            .where((p) =>
                p.planoId == _planoId ||
                (_plano != null && p.planoChave == _plano!.chave))
            .firstOrNull;
        if (preco != null) {
          _planoPreco = preco;
          final metodos = <MetodoPagamento>[];
          if (preco.aceitaCartao) metodos.add(MetodoPagamento.cartao);
          if (preco.aceitaPix) metodos.add(MetodoPagamento.pix);
          if (preco.aceitaBoleto) metodos.add(MetodoPagamento.boleto);
          if (metodos.isNotEmpty) {
            _metodosDisponiveis = metodos;
            if (_metodoPagamento != null && !_metodosDisponiveis.contains(_metodoPagamento)) {
              _metodoPagamento = null;
            }
          }
        }
      }
    } catch (_) {}

    // Plano empresarial SEM empresa viraria assinatura de pessoa física
    // (ex.: refresh no web perdeu o empresaId). O backend também precisa
    // recusar isso — esta trava é só para o usuário não chegar até lá.
    if (_plano!.isEmpresarial && _empresaId == null) {
      return 'Para o plano empresarial, cadastre os dados da empresa primeiro.';
    }
    return null;
  }

  Future<void> _retomarAposRedirect(Map<String, String> query) async {
    final status = query['redirect_status'];
    final setupIntentId = query['setup_intent'];
    final contexto = lerContextoRedirect();

    _planoId = contexto?['planoId'];
    _planoNome = contexto?['planoNome'];
    _empresaId = contexto?['empresaId'];
    _metodoPagamento = MetodoPagamento.cartao; 

    if (status != 'succeeded' || setupIntentId == null || _planoId == null) {
      setState(() {
        _isLoading = false;
        _errorMessage = status == 'succeeded'
            ? 'Não foi possível retomar automaticamente. Selecione o plano novamente.'
            : 'A confirmação do cartão não foi concluída. Tente novamente.';
      });
      return;
    }

    // Mesmas travas do fluxo normal: o contexto salvo antes do redirect
    // pode ter se perdido (ex.: storage limpo) e vir sem empresaId.
    final erro = await _carregarPlano();
    if (!mounted) return;
    if (erro != null) {
      setState(() {
        _isLoading = false;
        _errorMessage = erro;
      });
      return;
    }

    setState(() => _isLoading = false);
    await _enviarAssinatura(setupIntentId: setupIntentId);
  }

  @override
  void dispose() {
    _cpfController.dispose();
    _telefoneController.dispose();
    _cepController.dispose();
    _logradouroController.dispose();
    _numeroController.dispose();
    _complementoController.dispose();
    _bairroController.dispose();
    _cidadeController.dispose();
    _estadoController.dispose();
    _nomeCartaoController.dispose();
    _nomeFocusNode.dispose();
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

  Future<void> _buscarCep() async {
    setState(() => _buscandoCep = true);
    final resultado = await EnderecoService.buscarPorCep(_cepController.text);
    if (!mounted) return;
    setState(() {
      _buscandoCep = false;
      if (resultado != null) {
        _logradouroController.text = resultado['logradouro'] ?? '';
        _bairroController.text = resultado['bairro'] ?? '';
        _cidadeController.text = resultado['cidade'] ?? '';
        _estadoController.text = resultado['estado'] ?? '';
      }
    });
  }

  Future<void> _selecionarMetodo(MetodoPagamento metodo) async {
    setState(() => _metodoPagamento = metodo);
    if (metodo != MetodoPagamento.cartao || _clientSecret != null) return;

    final token = await AuthStorage.getToken();
    if (!mounted || token == null) return;

    final Map<String, dynamic> result;
    try {
      result = await PagamentoService.criarSetupIntent(token: token, empresaId: _empresaId);
    } catch (e) {
      debugPrint('criarSetupIntent falhou: $e');
      _mostrarErro('Não foi possível carregar o pagamento com cartão. Tente novamente.');
      return;
    }
    if (!mounted) return;

    if (result['success'] == true) {
      final data = result['data'] as Map<String, dynamic>;
      final publishableKey = data['publishableKey']?.toString();
      final clientSecret = data['clientSecret']?.toString();
      if (publishableKey == null || clientSecret == null) {
        _mostrarErro('Resposta inválida do servidor de pagamento');
        return;
      }
      Stripe.publishableKey = publishableKey;
      if (!kIsWeb) await Stripe.instance.applySettings();
      setState(() => _clientSecret = clientSecret);
    } else {
      _mostrarErro(result['message']?.toString() ?? 'Erro ao iniciar pagamento com cartão');
    }
  }

  bool get _podeConfirmar {
    if (_isSubmitting) return false;
    if (_metodoPagamento == null) return false;

    if (_empresaId == null) {
      if (!CpfValidator.isValid(_cpfController.text)) return false;
    }

    if (_telefoneController.text.replaceAll(RegExp(r'\D'), '').length < 10) return false;
    if (_cepController.text.replaceAll(RegExp(r'\D'), '').length != 8) return false;
    if (_logradouroController.text.trim().isEmpty) return false;
    if (_numeroController.text.trim().isEmpty) return false;
    if (_bairroController.text.trim().isEmpty) return false;
    if (_cidadeController.text.trim().isEmpty) return false;
    if (_estadoController.text.trim().length != 2) return false;

    if (_metodoPagamento == MetodoPagamento.cartao) {
      if (_clientSecret == null) return false;
      if (_nomeCartaoController.text.trim().isEmpty) return false;
    }

    return true;
  }

  Future<void> _confirmar() async {
    if (_isSubmitting) return;
    if (!_enderecoValido && !_editandoEndereco) {
      // Resumo do endereço estava fechado mas algo está incompleto: abre.
      setState(() => _editandoEndereco = true);
    }
    if (!_formKey.currentState!.validate()) {
      _mostrarErro('Revise os campos destacados em vermelho');
      return;
    }
    if (_metodoPagamento == null) {
      _mostrarErro('Selecione a forma de pagamento');
      return;
    }
    if (_metodoPagamento == MetodoPagamento.cartao) {
      if (_clientSecret == null) {
        _mostrarErro('Aguarde o campo de cartão carregar');
        return;
      }
      if (_nomeCartaoController.text.trim().isEmpty) {
        _nomeFocusNode.requestFocus();
        _mostrarErro('Informe o nome impresso no cartão');
        return;
      }
    }

    final token = await AuthStorage.getToken();
    if (!mounted) return;
    if (token == null) {
      Navigator.pushReplacementNamed(context, '/login');
      return;
    }

    setState(() => _isSubmitting = true);

    final Map<String, dynamic> dadosResult;
    try {
      dadosResult = await PagamentoService.salvarDadosCobranca(
        token: token,
        cpf: _empresaId == null
            ? _cpfController.text.replaceAll(RegExp(r'\D'), '')
            : null,
        telefone: _telefoneController.text.replaceAll(RegExp(r'\D'), ''),
        endereco: {
          'cep': _cepController.text.replaceAll(RegExp(r'\D'), ''),
          'logradouro': _logradouroController.text.trim(),
          'numero': _numeroController.text.trim(),
          if (_complementoController.text.trim().isNotEmpty)
            'complemento': _complementoController.text.trim(),
          'bairro': _bairroController.text.trim(),
          'cidade': _cidadeController.text.trim(),
          'estado': _estadoController.text.trim().toUpperCase(),
        },
        empresaId: _empresaId,
      );
    } catch (e) {
      debugPrint('salvarDadosCobranca falhou: $e');
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _mostrarErro('Não foi possível conectar. Verifique sua internet e tente novamente.');
      return;
    }

    if (!mounted) return;
    if (dadosResult['success'] != true) {
      setState(() {
        _isSubmitting = false;
        _editandoEndereco = true;
      });
      _mostrarErro(dadosResult['message'] ?? 'Erro ao salvar dados de cobrança');
      return;
    }

    if (_metodoPagamento == MetodoPagamento.cartao) {
      if (_paymentMethodId == null && _setupIntentIdConfirmado == null) {
        setState(() => _isSubmitting = false);
        final ok = await _abrirModalCartao();
        if (!ok || !mounted) return;
        setState(() => _isSubmitting = true);
      }
      await _enviarAssinatura(
        paymentMethodId: _paymentMethodId,
        setupIntentId: _setupIntentIdConfirmado,
      );
    } else {
      await _enviarAssinatura();
    }
  }

  Future<bool> _abrirModalCartao() async {
    if (_clientSecret == null) {
      _mostrarErro('Aguarde o carregamento do pagamento');
      return false;
    }

    if (_nomeCartaoController.text.trim().isEmpty) {
      _nomeFocusNode.requestFocus();
      _mostrarErro('Informe o nome impresso no cartão');
      return false;
    }

    // Libera o foco de qualquer campo Flutter e fecha o teclado antes de abrir a modal
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    _nomeFocusNode.unfocus();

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
                else if (defaultTargetPlatform == TargetPlatform.iOS)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.divider),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: CardField(
                      enablePostalCode: false,
                      cursorColor: AppColors.primaryRed,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                      ),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                      onCardChanged: (d) => setSheet(() {
                        tempCard = d;
                        erroModal = null;
                      }),
                    ),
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
                          final email = await AuthStorage.getUserEmail();
                          if (kIsWeb) {
                            salvarContextoRedirect({
                              'planoId': ?_planoId,
                              'planoNome': ?_planoNome,
                              'empresaId': ?_empresaId,
                            });
                            await confirmWebSetupIntent(clientSecret: _clientSecret!);
                            _setupIntentIdConfirmado = _clientSecret!.split('_secret_').first;
                          } else {
                            final setupIntent = await Stripe.instance.confirmSetupIntent(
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
                            _paymentMethodId = setupIntent.paymentMethodId;
                            _setupIntentIdConfirmado = setupIntent.id;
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
                            erroModal = 'Não foi possível processar o cartão. Tente novamente.';
                          });
                        }
                      }
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryRed,
                  disabledBackgroundColor: AppColors.divider,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

  Future<void> _enviarAssinatura({String? paymentMethodId, String? setupIntentId}) async {
    final token = await AuthStorage.getToken();
    if (!mounted) return;
    if (token == null) {
      Navigator.pushReplacementNamed(context, '/login');
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final result = await PagamentoService.assinar(
        token: token,
        planoId: _planoId!,
        intervalo: _intervalo,
        metodoPagamento: _metodoPagamento!.valorApi,
        paymentMethodId: paymentMethodId,
        setupIntentId: setupIntentId,
        empresaId: _empresaId,
      );

      if (!mounted) return;

      if (result['success'] != true) {
        setState(() => _isSubmitting = false);
        await _tratarErroAssinatura(result);
        return;
      }

      await _tratarResultado(result['resultado'] as ResultadoAssinatura);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      debugPrint('assinar falhou: $e');
      _mostrarErro('Não foi possível confirmar a assinatura. Tente novamente.');
    }
  }

  Future<void> _tratarResultado(ResultadoAssinatura r) async {
    if (r.liberado) {
      if (_empresaId != null) {
        setState(() => _isSubmitting = false);
        await _abrirTelaAguardando(r);
      } else {
        _irParaProximaTela();
      }
      return;
    }

    if (r.precisaConfirmarCartao) {
      await _confirmarAcaoCartao(r);
      return;
    }

    if (r.aguardandoPagamento) {
      setState(() => _isSubmitting = false);
      await _abrirTelaAguardando(r);
      return;
    }

    setState(() => _isSubmitting = false);
    _mostrarErro('Não foi possível concluir o pagamento. Tente novamente.');
  }

  Future<void> _confirmarAcaoCartao(ResultadoAssinatura r) async {
    try {
      if (kIsWeb) {
        await confirmWebPayment(clientSecret: r.clientSecret!);
      } else {
        await Stripe.instance.confirmPayment(
          paymentIntentClientSecret: r.clientSecret!,
        );
      }

      if (!mounted) return;
      await _aguardarAtivacao();
    } on StripeException catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _mostrarErro(e.error.localizedMessage ?? 'Não foi possível confirmar o cartão');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      debugPrint('confirmPayment: $e');
      _mostrarErro('Não foi possível confirmar o cartão. Tente novamente.');
    }
  }

  Future<void> _aguardarAtivacao() async {
    for (var tentativa = 0; tentativa < 10; tentativa++) {
      final token = await AuthStorage.getToken();
      if (!mounted || token == null || token.isEmpty) return;

      final res = await PagamentoService.consultarStatus(
        token: token,
        empresaId: _empresaId,
      );
      if (!mounted) return;

      if (res['success'] == true) {
        final status = res['status'] as StatusPagamento;
        final pronto = status.status == StatusAssinatura.ativa &&
            status.temAcesso &&
            (_empresaId == null || status.empresaStatus == 'ATIVA');
        if (pronto) {
          _irParaProximaTela();
          return;
        }
      }
      await Future.delayed(const Duration(seconds: 2));
    }

    // Não confirmou a tempo: NÃO libera a navegação. A tela de aguardo
    // continua consultando e só devolve `true` quando o acesso existir.
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    await _abrirTelaAguardando(ResultadoAssinatura(
      assinaturaId: '',
      status: StatusAssinatura.pendente,
      metodoPagamento: _metodoPagamento,
    ));
  }

  Future<void> _tratarErroAssinatura(Map<String, dynamic> result) async {
    final codigo = result['codigo']?.toString() ?? '';
    if (codigo == 'EMPRESA_OBRIGATORIA') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Este plano requer cadastro ou retomada da empresa.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushReplacementNamed(
        context,
        '/empresa/criar',
        arguments: {
          'planoId': _planoId,
          'planoNome': _planoNome,
        },
      );
      return;
    }

    // 14.3: Se o backend responder "Complete os dados de cobrança antes de continuar", retorne o cliente para esta etapa.
    final msg = result['message']?.toString() ?? '';
    if (msg.toLowerCase().contains('dados de cobrança') ||
        codigo == 'DADOS_COBRANCA_INCOMPLETOS') {
      setState(() {
        _isSubmitting = false;
        _editandoEndereco = true;
      });
      _mostrarErro(msg.isNotEmpty ? msg : 'Complete os dados de cobrança antes de continuar');
      return;
    }

    if (codigo != 'PAGAMENTO_EM_ABERTO') {
      _mostrarErro(result['message']?.toString() ?? 'Erro ao confirmar assinatura');
      return;
    }

    final erro = result['erro'] as Map<String, dynamic>?;
    final metodoPendente = MetodoPagamentoX.deApi(erro?['metodoPagamento']?.toString());

    if (metodoPendente != null && metodoPendente != _metodoPagamento) {
      final escolha = await _perguntarSobrePendente(metodoPendente, erro);
      if (escolha == null || escolha == _EscolhaPendente.voltar) return;

      if (escolha == _EscolhaPendente.trocar) {
        await _cancelarPendenteERepetir();
        return;
      }
    }

    await _abrirTelaAguardando(
      ResultadoAssinatura(
        assinaturaId: erro?['assinaturaId']?.toString() ?? '',
        status: StatusAssinatura.pendente,
        metodoPagamento: metodoPendente ?? _metodoPagamento,
        urlFatura: erro?['urlFatura']?.toString(),
        pix: metodoPendente == MetodoPagamento.pix
            ? (DadosPix.deJson(erro?['pix'] as Map<String, dynamic>?) ??
                (erro?['copiaECola'] != null
                    ? DadosPix(
                        copiaECola: erro!['copiaECola'].toString(),
                        qrCodeUrlPng: erro['qrCodeUrlPng']?.toString(),
                        qrCodeUrlSvg: erro['qrCodeUrlSvg']?.toString(),
                        instrucoesUrl: erro['instrucoesUrl']?.toString(),
                        expiraEm: DateTime.tryParse(erro['expiraEm']?.toString() ?? ''),
                      )
                    : null))
            : null,
        boleto: metodoPendente == MetodoPagamento.boleto
            ? DadosBoleto(
                pdfUrl: erro?['urlFatura']?.toString(),
                linhaDigitavel: erro?['linhaDigitavel']?.toString(),
                vencimento: DateTime.tryParse(erro?['expiraEm']?.toString() ?? ''),
              )
            : null,
      ),
    );
  }

  Future<_EscolhaPendente?> _perguntarSobrePendente(
    MetodoPagamento metodoPendente,
    Map<String, dynamic>? erro,
  ) {
    final expira = DateTime.tryParse(erro?['expiraEm']?.toString() ?? '');
    final nome = metodoPendente.label;
    final novo = _metodoPagamento?.label ?? 'outro método';
    final podeTrocar = metodoPendente != MetodoPagamento.boleto;

    return showDialog<_EscolhaPendente>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Você já tem um $nome em aberto'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              podeTrocar
                  ? 'Só é possível ter uma cobrança por vez. Você pode ver o '
                      '$nome atual ou cancelá-lo para pagar com $novo.'
                  : 'Boletos já emitidos não podem ser cancelados. Pague este '
                      'boleto ou aguarde o vencimento para escolher outro método.',
              style: const TextStyle(height: 1.4),
            ),
            if (expira != null) ...[
              const SizedBox(height: 12),
              Text('O $nome vence em ${_formatarData(expira)}.',
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            ],
          ],
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _EscolhaPendente.voltar),
            child: const Text('Voltar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _EscolhaPendente.ver),
            child: Text('Ver $nome', style: const TextStyle(color: AppColors.textSecondary)),
          ),
          if (podeTrocar)
            TextButton(
              onPressed: () => Navigator.pop(ctx, _EscolhaPendente.trocar),
              child: Text('Cancelar e pagar com $novo',
                  style: const TextStyle(
                      color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  Future<void> _cancelarPendenteERepetir() async {
    final token = await AuthStorage.getToken();
    if (!mounted || token == null) return;

    setState(() => _isSubmitting = true);

    final res = await PagamentoService.cancelarPendente(
      token: token,
      empresaId: _empresaId,
    );
    if (!mounted) return;

    if (res['success'] != true) {
      setState(() => _isSubmitting = false);

      if (res['codigo'] == 'BOLETO_NAO_CANCELAVEL') {
        _mostrarErro(res['message']?.toString() ??
            'Boletos emitidos não podem ser cancelados');
        return;
      }

      if (res['codigo'] == 'PAGAMENTO_JA_CONFIRMADO') {
        _mostrarErro('Seu pagamento anterior foi confirmado. Verificando...');
        await _abrirTelaAguardando(ResultadoAssinatura(
          assinaturaId: '',
          status: StatusAssinatura.pendente,
          metodoPagamento: _metodoPagamento,
        ));
        return;
      }

      _mostrarErro(res['message']?.toString() ?? 'Não foi possível cancelar a cobrança');
      return;
    }

    await _enviarAssinatura(
      paymentMethodId: _paymentMethodId,
      setupIntentId: _setupIntentIdConfirmado,
    );
  }

  String _formatarData(DateTime d) {
    final dia = d.day.toString().padLeft(2, '0');
    final mes = d.month.toString().padLeft(2, '0');
    final hora = d.hour.toString().padLeft(2, '0');
    final min = d.minute.toString().padLeft(2, '0');
    return '$dia/$mes às $hora:$min';
  }

  Future<void> _abrirTelaAguardando(ResultadoAssinatura r) async {
    final liberou = await Navigator.push<dynamic>(
      context,
      MaterialPageRoute(
        builder: (_) => AguardandoPagamentoScreen(resultado: r, empresaId: _empresaId),
      ),
    );
    if (!mounted) return;
    if (liberou == true) {
      _irParaProximaTela();
    } else if (liberou == 'cancelado') {
      // 14.9: Limpa o método e volta para a seleção
      setState(() {
        _metodoPagamento = null;
        _isSubmitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cobrança cancelada. Escolha outra forma de pagamento.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _irParaProximaTela() async {
    // A role (ADMIN_EMPRESA) foi concedida pelo BACKEND ao confirmar o
    // pagamento. `atualizarUsuarioDoServidor` consulta GET /auth/me e, se a
    // função mudou em relação ao JWT, renova o token e reconecta o WebSocket.
    bool sincronizado = false;
    try {
      sincronizado = await AuthStorage.atualizarUsuarioDoServidor();
      if (!sincronizado) {
        await Future.delayed(const Duration(seconds: 1));
        sincronizado = await AuthStorage.atualizarUsuarioDoServidor();
      }
      await AssinaturaStore.instancia.carregar(empresaId: _empresaId);
    } catch (e) {
      debugPrint('refresh pós-pagamento falhou: $e');
    }
    if (!mounted) return;

    if (!sincronizado) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Pagamento confirmado! Sincronizando dados da sua assinatura...',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushReplacementNamed(context, '/home');
      return;
    }

    if (_empresaId != null) {
      final contextoEmpresarialAtivo =
          await AuthStorage.temContextoEmpresarialAtivo();
      final promocaoConfirmada = await AuthStorage.isEmpresaAdmin();
      final empIdConfirmado = await AuthStorage.getEmpresaId();
      if (!mounted) return;
      if (!contextoEmpresarialAtivo ||
          empIdConfirmado == null ||
          empIdConfirmado.isEmpty) {
        setState(() => _isSubmitting = false);
        _mostrarErro(
          'Aguardando confirmação do contexto empresarial. Tente novamente em instantes.',
        );
        return;
      }
      if (promocaoConfirmada) {
        Navigator.pushReplacementNamed(context, '/empresa/funcionarios',
            arguments: {'empresaId': empIdConfirmado});
        return;
      }
    }
    Navigator.pushReplacementNamed(context, '/home');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSubmitting,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text('Pagamento'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _isSubmitting ? null : () => Navigator.pop(context),
          ),
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primaryRed))
            : _errorMessage != null
                ? _buildErro()
                : _buildFormulario(),
      ),
    );
  }

  Widget _buildErro() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: AppColors.primaryRed, size: 48),
            const SizedBox(height: 16),
            Text(_errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _errorMessage = null;
                });
                _iniciar();
              },
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryRed),
              child: const Text('Tentar novamente', style: TextStyle(color: Colors.white)),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pushReplacementNamed(context, '/plans'),
              child: const Text('Voltar aos planos',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFormulario() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth > 900;
        final formWidget = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: _buildFormContent(),
        );

        if (isDesktop && _plano != null) {
          return SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                formWidget,
                const SizedBox(width: 48),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 350),
                  child: _buildBeneficiosCard(),
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_plano != null) ...[
                    _buildBeneficiosCard(),
                    const SizedBox(height: 24),
                  ],
                  _buildFormContent(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFormContent() {
    return Form(
      key: _formKey,
      onChanged: () => setState(() {}),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_empresaId != null) const EtapasAssinatura(atual: 2),
          if (_planoNome != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 24),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.primaryRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.primaryRed.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.workspace_premium, color: AppColors.primaryRed),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _planoPreco != null
                          ? 'Plano selecionado: $_planoNome — ${_planoPreco!.valorFormatado}/mês'
                          : 'Plano selecionado: $_planoNome',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, color: AppColors.primaryRed),
                    ),
                  ),
                ],
              ),
            ),
          const Text('Dados de cobrança',
              style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
          const SizedBox(height: 16),
          if (_empresaId == null) ...[
            TextFormField(
              controller: _cpfController,
              decoration: const InputDecoration(labelText: 'CPF', border: OutlineInputBorder()),
              keyboardType: TextInputType.number,
              inputFormatters: [MaskTextInputFormatter('000.000.000-00')],
              validator: (v) {
                if (v == null || v.isEmpty) return 'Informe o CPF';
                if (!CpfValidator.isValid(v)) return 'CPF inválido';
                return null;
              },
            ),
            const SizedBox(height: 16),
          ],
          if (_enderecoPreenchido && !_editandoEndereco)
            _buildResumoEndereco()
          else ...[
          TextFormField(
            controller: _telefoneController,
            decoration: const InputDecoration(labelText: 'Telefone', border: OutlineInputBorder()),
            keyboardType: TextInputType.phone,
            inputFormatters: [TelefoneInputFormatter()],
            validator: (v) {
              final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
              return digits.length < 10 ? 'Telefone inválido' : null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _cepController,
            decoration: InputDecoration(
              labelText: 'CEP',
              border: const OutlineInputBorder(),
              suffixIcon: _buscandoCep
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                          width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : null,
            ),
            keyboardType: TextInputType.number,
            inputFormatters: [MaskTextInputFormatter('00000-000')],
            onChanged: (v) {
              if (v.replaceAll(RegExp(r'\D'), '').length == 8) _buscarCep();
            },
            validator: (v) =>
                (v ?? '').replaceAll(RegExp(r'\D'), '').length != 8 ? 'CEP inválido' : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _logradouroController,
            decoration: const InputDecoration(labelText: 'Endereço', border: OutlineInputBorder()),
            validator: (v) => (v == null || v.isEmpty) ? 'Informe o endereço' : null,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _numeroController,
                  decoration:
                      const InputDecoration(labelText: 'Número', border: OutlineInputBorder()),
                  keyboardType: TextInputType.number,
                  validator: (v) => (v == null || v.isEmpty) ? 'Obrigatório' : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: _complementoController,
                  decoration: const InputDecoration(
                      labelText: 'Complemento (opcional)', border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _bairroController,
            decoration: const InputDecoration(labelText: 'Bairro', border: OutlineInputBorder()),
            validator: (v) => (v == null || v.isEmpty) ? 'Informe o bairro' : null,
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  controller: _cidadeController,
                  decoration:
                      const InputDecoration(labelText: 'Cidade', border: OutlineInputBorder()),
                  validator: (v) => (v == null || v.isEmpty) ? 'Obrigatório' : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _estadoController,
                  decoration: const InputDecoration(
                      labelText: 'UF', border: OutlineInputBorder(), counterText: ''),
                  maxLength: 2,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  validator: (v) => (v == null || v.length != 2) ? 'UF' : null,
                ),
              ),
            ],
          ),
          ],
          const SizedBox(height: 24),
          const Text('Forma de pagamento',
              style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
          const SizedBox(height: 16),
          Row(
            children: _metodosDisponiveis.map((m) {
              final selecionado = _metodoPagamento == m;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: _isSubmitting
                        ? null
                        : () {
                            if (_formKey.currentState?.validate() == true) {
                              _selecionarMetodo(m);
                            }
                          },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      decoration: BoxDecoration(
                        color: selecionado ? AppColors.primaryRed.withValues(alpha: 0.1) : null,
                        border: Border.all(
                          color: selecionado ? AppColors.primaryRed : AppColors.divider,
                          width: selecionado ? 2 : 1,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          Icon(m.icone,
                              color:
                                  selecionado ? AppColors.primaryRed : AppColors.textSecondary),
                          const SizedBox(height: 8),
                          Text(m.label,
                              style: TextStyle(
                                color:
                                    selecionado ? AppColors.primaryRed : AppColors.textSecondary,
                                fontWeight: selecionado ? FontWeight.w600 : FontWeight.normal,
                              )),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          if (_metodoPagamento == MetodoPagamento.cartao) _buildCartaoForm(),
          if (_metodoPagamento == MetodoPagamento.pix)
            _buildAviso('Depois de confirmar, você receberá o QR Code e o código Copia e Cola do PIX. '
                'O pagamento compensa em segundos e seu acesso é liberado automaticamente.'),
          if (_metodoPagamento == MetodoPagamento.boleto)
            _buildAviso('Depois de confirmar, você recebe o boleto. '
                'O acesso libera após a compensação — até 2 dias úteis.'),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _podeConfirmar ? _confirmar : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryRed,
                disabledBackgroundColor: AppColors.divider,
                disabledForegroundColor: AppColors.textSecondary,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: _isSubmitting
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : Text(
                      _metodoPagamento == MetodoPagamento.pix
                          ? 'Gerar PIX e continuar'
                          : 'Confirmar assinatura',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: _podeConfirmar ? Colors.white : AppColors.textSecondary,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBeneficiosCard() {
    if (_plano == null) return const SizedBox.shrink();

    final itens = BeneficiosPlano.itens(_plano!.chave);
    final heranca = BeneficiosPlano.textoHeranca(_plano!.chave);

    if (itens.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Benefícios do plano',
              style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
          const SizedBox(height: 16),

          if (heranca != null) ...[
            const SizedBox(height: 4),
            Text(heranca,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary)),
            const SizedBox(height: 12),
          ],

          ...itens.map(_buildFeature),

          if (_plano!.maxUsuarios != null)
            _buildFeature(BeneficiosPlano.limiteUsuarios(_plano!.maxUsuarios!)),
        ],
      ),
    );
  }

  Widget _buildFeature(String texto) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_circle, color: AppColors.primaryRed, size: 20),
          const SizedBox(width: 12),
          Expanded(
              child: Text(texto,
                  style: const TextStyle(color: AppColors.textSecondary, height: 1.4))),
        ],
      ),
    );
  }

  Widget _buildCartaoForm() {
    if (_clientSecret == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            const CircularProgressIndicator(color: AppColors.primaryRed),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => _selecionarMetodo(MetodoPagamento.cartao),
              child: const Text('Demorando? Toque para tentar de novo',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            ),
          ],
        ),
      );
    }

    final cartaoConfirmado = _setupIntentIdConfirmado != null || _paymentMethodId != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          focusNode: _nomeFocusNode,
          controller: _nomeCartaoController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            _nomeFocusNode.unfocus();
            _abrirModalCartao();
          },
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Nome impresso no cartão',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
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

  Widget _buildAviso(String texto) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AppColors.divider.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: 12),
          Expanded(child: Text(texto, style: const TextStyle(color: AppColors.textSecondary))),
        ],
      ),
    );
  }

  Widget _buildResumoEndereco() {
    final comp = _complementoController.text.trim();
    final linha1 = '${_logradouroController.text.trim()}, ${_numeroController.text.trim()}'
        '${comp.isEmpty ? '' : ' - $comp'}';
    final linha2 = '${_bairroController.text.trim()} · ${_cidadeController.text.trim()}/'
        '${_estadoController.text.trim()} · CEP ${_cepController.text}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.divider),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.location_on_outlined, color: AppColors.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Endereço da empresa',
                    style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                const SizedBox(height: 4),
                Text(linha1, style: const TextStyle(color: AppColors.textSecondary, height: 1.4)),
                Text(linha2, style: const TextStyle(color: AppColors.textSecondary, height: 1.4)),
                Text('Tel. ${_telefoneController.text}',
                    style: const TextStyle(color: AppColors.textSecondary, height: 1.4)),
              ],
            ),
          ),
          TextButton(
            onPressed: _isSubmitting ? null : () => setState(() => _editandoEndereco = true),
            child: const Text('Alterar', style: TextStyle(color: AppColors.primaryRed)),
          ),
        ],
      ),
    );
  }
}