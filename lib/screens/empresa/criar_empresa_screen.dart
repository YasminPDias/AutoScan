import 'dart:async';

import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/services/empresa/utils/cnpj_validator.dart';
import 'package:autex/services/empresa/utils/consulta_cnpj_service.dart';
import 'package:autex/services/payment/apple_iap_service.dart';
import 'package:flutter/material.dart';
import 'package:autex/services/payment/cobranca_utils.dart';
import 'package:autex/widgets/etapas_assinatura.dart';

import '../../theme/app_colors.dart';
import '../../services/auth_storage.dart';
import '../../services/empresa/empresa_service.dart';

/// Etapa 1 de 2 do plano empresarial.
///
/// Fluxo: usuário digita o CNPJ → consulta pública preenche o resto →
/// ele revisa → salvamos a empresa como PENDENTE → pagamento.
///
/// Importante: esta tela NÃO promove o usuário. A role ADMIN_EMPRESA só é
/// concedida pelo backend quando o pagamento é confirmado (webhook), e o app
/// só fica sabendo disso relendo o usuário do servidor ao fim do pagamento.
class CriarEmpresaScreen extends StatefulWidget {
  const CriarEmpresaScreen({super.key});

  @override
  State<CriarEmpresaScreen> createState() => _CriarEmpresaScreenState();
}

class _CriarEmpresaScreenState extends State<CriarEmpresaScreen> {
  final _formKey = GlobalKey<FormState>();

  final _cnpjController = TextEditingController();
  final _razaoSocialController = TextEditingController();
  final _nomeFantasiaController = TextEditingController();
  final _emailController = TextEditingController();
  final _telefoneController = TextEditingController();
  final _cepController = TextEditingController();
  final _logradouroController = TextEditingController();
  final _numeroController = TextEditingController();
  final _complementoController = TextEditingController();
  final _bairroController = TextEditingController();
  final _cidadeController = TextEditingController();
  String? _uf;

  bool _argsLidos = false;
  bool _isLoading = false;
  bool _consultandoCnpj = false;
  bool _buscandoCep = false;
  String? _ultimoCnpjConsultado;
  DadosCnpj? _dadosReceita;

  String? _planoId;
  String? _planoNome;
  bool _isReativacao = false;
  String? _empresaSuspensaId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsLidos) return;
    _argsLidos = true;

    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    _planoId = args?['planoId']?.toString();
    _planoNome = args?['planoNome']?.toString();
    _isReativacao = args?['reativacao'] == true;
    _empresaSuspensaId = args?['empresaId']?.toString();

    final empresaSuspensa = args?['empresaSuspensa'] as Map<String, dynamic>?;
    if (empresaSuspensa != null) {
      final cnpj = empresaSuspensa['cnpj']?.toString() ?? '';
      _cnpjController.text = cnpj;
      _ultimoCnpjConsultado = CnpjValidator.limpar(cnpj);
      _razaoSocialController.text = empresaSuspensa['razaoSocial']?.toString() ?? '';
      _nomeFantasiaController.text = empresaSuspensa['nomeFantasia']?.toString() ?? '';
      _emailController.text = empresaSuspensa['emailContato']?.toString() ?? '';
      final tel = empresaSuspensa['telefone']?.toString();
      if (tel != null && tel.isNotEmpty) {
        _telefoneController.text = _formatarTelefone(tel.replaceAll(RegExp(r'\D'), ''));
      }
      _cidadeController.text = empresaSuspensa['cidade']?.toString() ?? '';
      final uf = empresaSuspensa['estado']?.toString().toUpperCase();
      if (uf != null && kUfs.contains(uf)) _uf = uf;
    }

    // Sem plano (ex.: refresh no web perdeu os arguments) não adianta deixar
    // o usuário preencher tudo para falhar no pagamento. Volta para Planos.
    if (_planoId == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Escolha um plano para continuar.'),
          behavior: SnackBarBehavior.floating,
        ));
        Navigator.pushReplacementNamed(context, '/plans');
      });
    }
  }

  @override
  void dispose() {
    for (final c in [
      _cnpjController,
      _razaoSocialController,
      _nomeFantasiaController,
      _emailController,
      _telefoneController,
      _cepController,
      _logradouroController,
      _numeroController,
      _complementoController,
      _bairroController,
      _cidadeController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _mostrarErro(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: AppColors.primaryRed,
      behavior: SnackBarBehavior.floating,
    ));
  }

  // ---------------------------------------------------------------------------
  // Consultas de apoio (nunca bloqueiam o formulário)
  // ---------------------------------------------------------------------------

  Future<void> _onCnpjChanged(String valor) async {
    final limpo = CnpjValidator.limpar(valor);
    if (limpo.length != 14 || !CnpjValidator.isValid(limpo)) return;
    if (limpo == _ultimoCnpjConsultado) return;
    _ultimoCnpjConsultado = limpo;

    setState(() => _consultandoCnpj = true);
    final dados = await ConsultaCnpjService.buscar(limpo);
    if (!mounted) return;

    // O usuário pode ter trocado o CNPJ enquanto a consulta rodava.
    if (CnpjValidator.limpar(_cnpjController.text) != limpo) {
      setState(() => _consultandoCnpj = false);
      return;
    }

    setState(() {
      _consultandoCnpj = false;
      _dadosReceita = dados;
      if (dados == null) return;

      void preencher(TextEditingController c, String? v) {
        if (v != null && v.isNotEmpty) c.text = v;
      }

      preencher(_razaoSocialController, dados.razaoSocial);
      preencher(_nomeFantasiaController, dados.nomeFantasia);
      if (_emailController.text.trim().isEmpty) preencher(_emailController, dados.email);
      if (_telefoneController.text.trim().isEmpty && dados.telefone != null) {
        _telefoneController.text = _formatarTelefone(dados.telefone!);
      }
      if (dados.cep != null && dados.cep!.length == 8) {
        _cepController.text = '${dados.cep!.substring(0, 5)}-${dados.cep!.substring(5)}';
      }
      preencher(_logradouroController, dados.logradouro);
      preencher(_numeroController, dados.numero);
      preencher(_complementoController, dados.complemento);
      preencher(_bairroController, dados.bairro);
      preencher(_cidadeController, dados.cidade);
      if (dados.uf != null && kUfs.contains(dados.uf)) _uf = dados.uf;
    });
  }

  Future<void> _buscarCep() async {
    setState(() => _buscandoCep = true);
    final r = await EnderecoService.buscarPorCep(_cepController.text);
    if (!mounted) return;
    setState(() {
      _buscandoCep = false;
      if (r == null) return;
      _logradouroController.text = r['logradouro'] ?? _logradouroController.text;
      _bairroController.text = r['bairro'] ?? _bairroController.text;
      _cidadeController.text = r['cidade'] ?? _cidadeController.text;
      final uf = r['estado']?.toString().toUpperCase();
      if (uf != null && kUfs.contains(uf)) _uf = uf;
    });
  }

  String _formatarTelefone(String digitos) {
    if (digitos.length == 11) {
      return '(${digitos.substring(0, 2)}) ${digitos.substring(2, 7)}-${digitos.substring(7)}';
    }
    if (digitos.length == 10) {
      return '(${digitos.substring(0, 2)}) ${digitos.substring(2, 6)}-${digitos.substring(6)}';
    }
    return digitos;
  }

  // ---------------------------------------------------------------------------
  // Envio
  // ---------------------------------------------------------------------------

  Future<void> _salvar() async {
    if (_isLoading) return;
    if (!_formKey.currentState!.validate()) {
      _mostrarErro('Revise os campos destacados em vermelho');
      return;
    }
    if (_planoId == null) return;

    setState(() => _isLoading = true);
    try {
      final token = await AuthStorage.getToken();
      if (!mounted) return;
      if (token == null) {
        Navigator.pushReplacementNamed(context, '/login');
        return;
      }

      final telefone = _telefoneController.text.replaceAll(RegExp(r'\D'), '');

      // O backend deve ser idempotente aqui: se este usuário já tem uma
      // empresa PENDENTE (mesmo CNPJ), devolve ela em vez de dar erro.
      final result = await EmpresaService.criar(
        token: token,
        razaoSocial: _razaoSocialController.text.trim(),
        nomeFantasia: _nomeFantasiaController.text.trim(),
        cnpj: CnpjValidator.limpar(_cnpjController.text),
        emailContato: _emailController.text.trim().toLowerCase(),
        telefone: telefone,
        cidade: _cidadeController.text.trim(),
        estado: _uf!,
      );
      if (!mounted) return;

      if (result['success'] != true) {
        if (result['codigo'] == 'EMPRESA_JA_ATIVA') {
          final sincronizado = await AuthStorage.atualizarUsuarioDoServidor();
          if (!sincronizado) {
            _mostrarErro('Sua empresa já está ativa, mas não foi possível sincronizar seus dados. Tente novamente.');
            return;
          }
          final contextoAtivo = await AuthStorage.temContextoEmpresarialAtivo();
          if (!contextoAtivo) {
            _mostrarErro('Não foi possível confirmar o contexto da empresa ativa. Tente novamente.');
            return;
          }
          await AssinaturaStore.instancia.recarregar();
          if (!mounted) return;
          Navigator.pushReplacementNamed(context, '/home');
          return;
        }
        if (result['codigo'] == 'PAGAMENTO_EM_ABERTO' && result['empresaId'] != null) {
          final existingEmpresaId = result['empresaId'].toString();
          if (AppleIapService.suportado) {
            await _pagarEmpresaComApple(existingEmpresaId);
            return;
          }
          Navigator.pushReplacementNamed(
            context,
            '/pagamento',
            arguments: {
              'planoId': _planoId,
              'planoNome': _planoNome,
              'empresaId': existingEmpresaId,
              'telefone': telefone,
              'endereco': {
                'cep': _cepController.text.replaceAll(RegExp(r'\D'), ''),
                'logradouro': _logradouroController.text.trim(),
                'numero': _numeroController.text.trim(),
                'complemento': _complementoController.text.trim(),
                'bairro': _bairroController.text.trim(),
                'cidade': _cidadeController.text.trim(),
                'estado': _uf,
              },
            },
          );
          return;
        }
        _mostrarErro(result['message']?.toString() ?? 'Não foi possível salvar a empresa');
        return;
      }

      final empresaId = (result['data'] as Map<String, dynamic>?)?['id']?.toString() ?? _empresaSuspensaId;
      if (empresaId == null) {
        _mostrarErro('Resposta inválida do servidor. Tente novamente.');
        return;
      }

      // NADA de AuthStorage.saveUser(isEmpresaAdmin: true) aqui.
      // A empresa ainda não está paga; quem decide a role é o backend.

      if (AppleIapService.suportado) {
        await _pagarEmpresaComApple(empresaId);
        return;
      }

      Navigator.pushReplacementNamed(
        context,
        '/pagamento',
        arguments: {
          'planoId': _planoId,
          'planoNome': _planoNome,
          'empresaId': empresaId,
          // Pré-preenche a cobrança: o usuário não digita o endereço de novo.
          'telefone': telefone,
          'endereco': {
            'cep': _cepController.text.replaceAll(RegExp(r'\D'), ''),
            'logradouro': _logradouroController.text.trim(),
            'numero': _numeroController.text.trim(),
            'complemento': _complementoController.text.trim(),
            'bairro': _bairroController.text.trim(),
            'cidade': _cidadeController.text.trim(),
            'estado': _uf,
          },
        },
      );
    } catch (_) {
      _mostrarErro('Não foi possível conectar. Verifique sua internet e tente novamente.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _pagarEmpresaComApple(String empresaId) async {
    final produtos = await AppleIapService.instancia.carregarProdutos();
    if (!mounted) return;

    final preco = AppleIapService.instancia.precos
        .where((p) => p.planoId == _planoId || p.planoChave == 'EMPRESARIAL')
        .firstOrNull;
    final productId = preco?.appleProductId;
    final produto = productId != null ? produtos[productId] : null;
    if (produto == null) {
      _mostrarErro('Plano empresarial indisponível na App Store no momento.');
      return;
    }

    final completer = Completer<ResultadoIap>();
    final sub = AppleIapService.instancia.eventos.listen((evento) {
      if (evento.evento != EventoIap.processando && !completer.isCompleted) {
        completer.complete(evento);
      }
    });

    try {
      final erroImediato = await AppleIapService.instancia.comprar(
        produto,
        empresaId: empresaId,
      );
      if (erroImediato != null) {
        if (mounted) {
          _mostrarErro(
            erroImediato.mensagem ?? 'Não foi possível iniciar a compra.',
          );
        }
        return;
      }

      final resultado = await completer.future;
      if (!mounted) return;

      switch (resultado.evento) {
        case EventoIap.ativado:
          Navigator.pushNamedAndRemoveUntil(context, '/home', (_) => false);
        case EventoIap.cancelado:
          break;
        case EventoIap.aguardandoAprovacao:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Compra aguardando aprovação do responsável.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        case EventoIap.inativo:
        case EventoIap.nadaARestaurar:
        case EventoIap.erro:
          _mostrarErro(
            resultado.mensagem ?? 'Não foi possível concluir a assinatura.',
          );
        case EventoIap.processando:
          break;
      }
    } finally {
      await sub.cancel();
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isLoading,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text('Dados da empresa'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _isLoading ? null : () => Navigator.pop(context),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: AutofillGroup(
                child: Form(
                  key: _formKey,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const EtapasAssinatura(atual: 1),
                      if (_planoNome != null) _buildPlanoBanner(),
                      if (_isReativacao) _buildReativacaoBanner(),
                      _secao('Identificação'),
                      _buildCnpj(),
                      if (_dadosReceita != null) _buildAvisoReceita(),
                      _campo(
                        controller: _razaoSocialController,
                        label: 'Razão social',
                        hint: 'Ex: Oficina Silva LTDA',
                        capitalization: TextCapitalization.words,
                        validator: _obrigatorio,
                      ),
                      _campo(
                        controller: _nomeFantasiaController,
                        label: 'Nome fantasia (opcional)',
                        hint: 'Ex: Oficina Silva',
                        capitalization: TextCapitalization.words,
                      ),
                      _secao('Contato'),
                      _campo(
                        controller: _emailController,
                        label: 'E-mail de contato',
                        hint: 'contato@empresa.com',
                        keyboardType: TextInputType.emailAddress,
                        autofill: const [AutofillHints.email],
                        validator: (v) {
                          final t = (v ?? '').trim();
                          if (t.isEmpty) return 'Informe o e-mail';
                          if (!kEmailRegex.hasMatch(t)) return 'E-mail inválido';
                          return null;
                        },
                      ),
                      _campo(
                        controller: _telefoneController,
                        label: 'Telefone',
                        hint: '(00) 00000-0000',
                        keyboardType: TextInputType.phone,
                        autofill: const [AutofillHints.telephoneNumber],
                        formatters: [TelefoneInputFormatter()],
                        validator: (v) {
                          final d = (v ?? '').replaceAll(RegExp(r'\D'), '');
                          return d.length < 10 ? 'Telefone inválido' : null;
                        },
                      ),
                      _secao('Endereço'),
                      _buildCep(),
                      _campo(
                        controller: _logradouroController,
                        label: 'Endereço',
                        autofill: const [AutofillHints.streetAddressLine1],
                        validator: _obrigatorio,
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _campo(
                              controller: _numeroController,
                              label: 'Número',
                              validator: _obrigatorio,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: _campo(
                              controller: _complementoController,
                              label: 'Complemento (opcional)',
                            ),
                          ),
                        ],
                      ),
                      _campo(
                        controller: _bairroController,
                        label: 'Bairro',
                        validator: _obrigatorio,
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: _campo(
                              controller: _cidadeController,
                              label: 'Cidade',
                              capitalization: TextCapitalization.words,
                              autofill: const [AutofillHints.addressCity],
                              validator: _obrigatorio,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: _buildUf()),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _buildBotao(),
                      const SizedBox(height: 12),
                      const Text(
                        'Sua empresa é ativada assim que o pagamento for confirmado.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _obrigatorio(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Campo obrigatório' : null;

  Widget _secao(String titulo) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 16),
        child: Text(titulo,
            style: const TextStyle(
                fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
      );

  Widget _buildPlanoBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primaryRed.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primaryRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.business, color: AppColors.primaryRed),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Plano selecionado: $_planoNome',
                style: const TextStyle(
                    fontWeight: FontWeight.w600, color: AppColors.primaryRed)),
          ),
        ],
      ),
    );
  }

  Widget _buildReativacaoBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF2E7D32).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2E7D32).withValues(alpha: 0.3)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.history, color: Color(0xFF2E7D32), size: 22),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'Reativação de empresa: Recuperamos os dados da sua empresa anterior. '
              'Você pode revisá-los ou editá-los antes de prosseguir.',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }


  Widget _buildCnpj() {
    return _campo(
      controller: _cnpjController,
      label: 'CNPJ',
      hint: '00.000.000/0000-00',
      keyboardType: TextInputType.visiblePassword, // teclado com letras e números, sem autocorreção
      capitalization: TextCapitalization.characters,
      formatters: [CnpjInputFormatter()],
      onChanged: _onCnpjChanged,
      suffix: _consultandoCnpj ? _spinner() : null,
      helper: 'Preenchemos os demais dados automaticamente quando possível.',
      validator: (v) {
        if (v == null || v.trim().isEmpty) return 'Informe o CNPJ';
        if (!CnpjValidator.isValid(v)) return 'CNPJ inválido';
        return null;
      },
    );
  }

  Widget _buildAvisoReceita() {
    final inativa = !_dadosReceita!.ativa;
    final cor = inativa ? const Color(0xFFF9A825) : const Color(0xFF388E3C);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(inativa ? Icons.warning_amber : Icons.check_circle_outline, color: cor, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              inativa
                  ? 'Este CNPJ consta como "${_dadosReceita!.situacao}" na Receita. '
                      'Confira se o número está correto.'
                  : 'Dados preenchidos a partir da Receita Federal. Confira antes de continuar.',
              style: const TextStyle(fontSize: 13, color: AppColors.textPrimary, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCep() {
    return _campo(
      controller: _cepController,
      label: 'CEP',
      hint: '00000-000',
      keyboardType: TextInputType.number,
      autofill: const [AutofillHints.postalCode],
      formatters: [MaskTextInputFormatter('00000-000')],
      suffix: _buscandoCep ? _spinner() : null,
      onChanged: (v) {
        if (v.replaceAll(RegExp(r'\D'), '').length == 8) _buscarCep();
      },
      validator: (v) =>
          (v ?? '').replaceAll(RegExp(r'\D'), '').length != 8 ? 'CEP inválido' : null,
    );
  }

  Widget _buildUf() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DropdownButtonFormField<String>(
        value: _uf,
        isExpanded: true,
        decoration: _decoracao('UF'),
        items: kUfs.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
        onChanged: (v) => setState(() => _uf = v),
        validator: (v) => v == null ? 'UF' : null,
      ),
    );
  }

  Widget _buildBotao() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _isLoading ? null : _salvar,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primaryRed,
          disabledBackgroundColor: AppColors.primaryRed.withValues(alpha: 0.6),
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: _isLoading
            ? const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(_isReativacao ? 'Confirmar dados e prosseguir' : 'Continuar para pagamento',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward, color: Colors.white, size: 18),
                ],
              ),
      ),
    );
  }

  Widget _spinner() => const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      );

  InputDecoration _decoracao(String label, {String? hint, Widget? suffix, String? helper}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 2,
      counterText: '',
      suffixIcon: suffix,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryRed, width: 2),
      ),
    );
  }

  Widget _campo({
    required TextEditingController controller,
    required String label,
    String? hint,
    String? helper,
    Widget? suffix,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.none,
    List<String>? autofill,
    List<dynamic>? formatters,
    ValueChanged<String>? onChanged,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: controller,
        enabled: !_isLoading,
        keyboardType: keyboardType,
        textCapitalization: capitalization,
        textInputAction: TextInputAction.next,
        autofillHints: autofill,
        autocorrect: false,
        inputFormatters: formatters?.cast(),
        onChanged: onChanged,
        decoration: _decoracao(label, hint: hint, suffix: suffix, helper: helper),
        validator: validator,
      ),
    );
  }
}