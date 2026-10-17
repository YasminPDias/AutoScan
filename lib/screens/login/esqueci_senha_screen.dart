import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/app_colors.dart';
import '../../utils/responsive.dart';
import '../../services/auth_service.dart';

/// Fluxo de redefinição de senha em uma única tela.
///
/// Steps: 0 = email → 1 = código → 2 = nova senha.
/// Ao concluir, redireciona para `/login`.
class EsqueciSenhaScreen extends StatefulWidget {
  const EsqueciSenhaScreen({super.key});

  @override
  State<EsqueciSenhaScreen> createState() => _EsqueciSenhaScreenState();
}

class _EsqueciSenhaScreenState extends State<EsqueciSenhaScreen> {
  int _step = 0;
  String _email = '';

  // Step 0
  final _emailController = TextEditingController();

  // Step 1
  final List<TextEditingController> _codigoControllers =
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _codigoFocusNodes = List.generate(6, (_) => FocusNode());
  int _cooldownSegundos = 0;
  Timer? _cooldownTimer;

  // Step 2
  final _novaSenhaController = TextEditingController();
  final _confirmarSenhaController = TextEditingController();
  bool _obscureNovaSenha = true;
  bool _obscureConfirmarSenha = true;

  bool _isLoading = false;
  String? _errorMessage;
  String? _successMessage;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _emailController.dispose();
    for (final c in _codigoControllers) {
      c.dispose();
    }
    for (final f in _codigoFocusNodes) {
      f.dispose();
    }
    _novaSenhaController.dispose();
    _confirmarSenhaController.dispose();
    super.dispose();
  }

  // ─── Helpers ───────────────────────────────────────────────────────

  void _iniciarCooldown() {
    _cooldownSegundos = 60;
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldownSegundos <= 0) {
        timer.cancel();
      } else {
        setState(() => _cooldownSegundos--);
      }
    });
  }

  String get _codigo => _codigoControllers.map((c) => c.text).join();

  void _limparCodigo() {
    for (final c in _codigoControllers) {
      c.clear();
    }
    _codigoFocusNodes[0].requestFocus();
  }

  String _mascararEmail(String email) {
    final at = email.indexOf('@');
    if (at <= 0) return email;
    return '${email[0]}***${email.substring(at)}';
  }

  void _irParaStep(int step) {
    setState(() {
      _step = step;
      _errorMessage = null;
      _successMessage = null;
    });
  }

  void _voltarStep() {
    if (_isLoading) return;
    if (_step == 0) {
      Navigator.pop(context);
      return;
    }
    if (_step == 1) {
      _cooldownTimer?.cancel();
      _cooldownSegundos = 0;
      for (final c in _codigoControllers) {
        c.clear();
      }
    }
    _irParaStep(_step - 1);
  }

  // ─── Step 0: enviar código ─────────────────────────────────────────

  Future<void> _enviarCodigo() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _errorMessage = 'Informe seu email.');
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _errorMessage = 'Informe um email válido.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final result = await AuthService.enviarCodigoReset(email: email);
      if (!mounted) return;

      if (result['success'] == true) {
        _email = email;
        _iniciarCooldown();
        _irParaStep(1);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _codigoFocusNodes[0].requestFocus();
        });
      } else {
        setState(
          () => _errorMessage = result['message'] ?? 'Erro ao enviar código.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Erro de conexão. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ─── Step 1: verificar código ──────────────────────────────────────

  Future<void> _verificarCodigo() async {
    if (_isLoading) return;
    final codigo = _codigo;
    if (codigo.length != 6) {
      setState(() => _errorMessage = 'Digite o código completo de 6 dígitos.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final result = await AuthService.verificarCodigoReset(
        email: _email,
        codigo: codigo,
      );
      if (!mounted) return;

      if (result['success'] == true) {
        _cooldownTimer?.cancel();
        _irParaStep(2);
      } else {
        _limparCodigo();
        setState(
          () => _errorMessage = result['message'] ?? 'Código inválido.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Erro de conexão. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _reenviarCodigo() async {
    if (_cooldownSegundos > 0 || _isLoading) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final result = await AuthService.enviarCodigoReset(email: _email);
      if (!mounted) return;

      if (result['success'] == true) {
        _limparCodigo();
        _iniciarCooldown();
        setState(() => _successMessage = 'Código reenviado com sucesso.');
      } else {
        setState(
          () => _errorMessage = result['message'] ?? 'Erro ao reenviar código.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Erro de conexão. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ─── Step 2: redefinir senha ───────────────────────────────────────

  Future<void> _redefinirSenha() async {
    final novaSenha = _novaSenhaController.text;
    final confirmarSenha = _confirmarSenhaController.text;

    if (novaSenha.isEmpty || confirmarSenha.isEmpty) {
      setState(() => _errorMessage = 'Preencha todos os campos.');
      return;
    }
    if (novaSenha.length < 6) {
      setState(
        () => _errorMessage = 'A senha deve ter no mínimo 6 caracteres.',
      );
      return;
    }
    if (novaSenha != confirmarSenha) {
      setState(() => _errorMessage = 'As senhas não coincidem.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final result = await AuthService.redefinirSenha(
        email: _email,
        novaSenha: novaSenha,
        confirmarSenha: confirmarSenha,
      );
      if (!mounted) return;

      if (result['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Senha redefinida com sucesso!'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.pushReplacementNamed(context, '/login');
      } else {
        setState(
          () => _errorMessage = result['message'] ?? 'Erro ao redefinir senha.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Erro de conexão. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ─── Build ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 0 && !_isLoading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _voltarStep();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: context.isDesktop ? 450 : double.infinity,
                ),
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(context.isDesktop ? 48 : 32),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: KeyedSubtree(
                        key: ValueKey(_step),
                        child: _buildStep(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep() {
    switch (_step) {
      case 1:
        return _buildStepCodigo();
      case 2:
        return _buildStepNovaSenha();
      default:
        return _buildStepEmail();
    }
  }

  // ─── Step 0 UI ─────────────────────────────────────────────────────

  Widget _buildStepEmail() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(
          icon: Icons.lock_reset_outlined,
          titulo: 'Esqueci minha senha',
          subtitulo:
              'Informe o email da sua conta e enviaremos um código de 6 dígitos para redefinir sua senha.',
        ),
        const SizedBox(height: 32),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          enabled: !_isLoading,
          decoration: const InputDecoration(
            hintText: 'Email',
            prefixIcon: Icon(Icons.email_outlined),
          ),
          onSubmitted: (_) => _enviarCodigo(),
        ),
        ..._buildMensagens(),
        const SizedBox(height: 24),
        _buildBotaoPrincipal(texto: 'Enviar código', onPressed: _enviarCodigo),
        const SizedBox(height: 16),
        _buildLink(
          texto: 'Voltar para o login',
          onPressed: _isLoading ? null : () => Navigator.pop(context),
        ),
      ],
    );
  }

  // ─── Step 1 UI ─────────────────────────────────────────────────────

  Widget _buildStepCodigo() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(
          icon: Icons.mark_email_unread_outlined,
          titulo: 'Digite o código',
          subtitulo: 'Enviamos um código de 6 dígitos para',
        ),
        const SizedBox(height: 4),
        Text(
          _mascararEmail(_email),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 32),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(6, (i) => _buildDigitField(i)),
        ),
        ..._buildMensagens(),
        const SizedBox(height: 24),
        _buildBotaoPrincipal(texto: 'Verificar', onPressed: _verificarCodigo),
        const SizedBox(height: 16),
        TextButton(
          onPressed:
              _cooldownSegundos > 0 || _isLoading ? null : _reenviarCodigo,
          child: Text(
            _cooldownSegundos > 0
                ? 'Reenviar código em ${_cooldownSegundos}s'
                : 'Reenviar código',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: _cooldownSegundos > 0
                  ? AppColors.textSecondary
                  : AppColors.primaryRed,
            ),
          ),
        ),
        _buildLink(
          texto: 'Alterar email',
          onPressed: _isLoading ? null : _voltarStep,
        ),
      ],
    );
  }

  // ─── Step 2 UI ─────────────────────────────────────────────────────

  Widget _buildStepNovaSenha() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(
          icon: Icons.password_outlined,
          titulo: 'Nova senha',
          subtitulo: 'Crie uma nova senha com no mínimo 6 caracteres.',
        ),
        const SizedBox(height: 32),
        TextField(
          controller: _novaSenhaController,
          obscureText: _obscureNovaSenha,
          autofocus: true,
          enabled: !_isLoading,
          decoration: InputDecoration(
            hintText: 'Nova senha',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              icon: Icon(
                _obscureNovaSenha
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () =>
                  setState(() => _obscureNovaSenha = !_obscureNovaSenha),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _confirmarSenhaController,
          obscureText: _obscureConfirmarSenha,
          enabled: !_isLoading,
          decoration: InputDecoration(
            hintText: 'Confirmar nova senha',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              icon: Icon(
                _obscureConfirmarSenha
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () => setState(
                () => _obscureConfirmarSenha = !_obscureConfirmarSenha,
              ),
            ),
          ),
          onSubmitted: (_) => _redefinirSenha(),
        ),
        ..._buildMensagens(),
        const SizedBox(height: 24),
        _buildBotaoPrincipal(
          texto: 'Redefinir senha',
          onPressed: _redefinirSenha,
        ),
      ],
    );
  }

  // ─── Componentes compartilhados ────────────────────────────────────

  Widget _buildHeader({
    required IconData icon,
    required String titulo,
    required String subtitulo,
  }) {
    return Column(
      children: [
        Icon(icon, size: 64, color: AppColors.primaryRed),
        const SizedBox(height: 24),
        Text(
          titulo,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          subtitulo,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
      ],
    );
  }

  List<Widget> _buildMensagens() {
    return [
      if (_successMessage != null) ...[
        const SizedBox(height: 16),
        _buildMensagemBox(
          texto: _successMessage!,
          cor: Colors.green,
          icone: Icons.check_circle_outline,
        ),
      ],
      if (_errorMessage != null) ...[
        const SizedBox(height: 16),
        _buildMensagemBox(
          texto: _errorMessage!,
          cor: AppColors.primaryRed,
          icone: Icons.error_outline,
        ),
      ],
    ];
  }

  Widget _buildMensagemBox({
    required String texto,
    required Color cor,
    required IconData icone,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cor.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icone, color: cor, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(texto, style: TextStyle(fontSize: 13, color: cor)),
          ),
        ],
      ),
    );
  }

  Widget _buildBotaoPrincipal({
    required String texto,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _isLoading ? null : onPressed,
        child: _isLoading
            ? const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(texto),
      ),
    );
  }

  Widget _buildLink({required String texto, VoidCallback? onPressed}) {
    return TextButton(
      onPressed: onPressed,
      child: Text(
        texto,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.primaryRed,
        ),
      ),
    );
  }

  Widget _buildDigitField(int index) {
    return Container(
      width: 44,
      height: 54,
      margin: EdgeInsets.only(
        left: index == 0 ? 0 : 4,
        right: index == 5 ? 0 : 4,
      ),
      child: TextField(
        controller: _codigoControllers[index],
        focusNode: _codigoFocusNodes[index],
        textAlign: TextAlign.center,
        textAlignVertical: TextAlignVertical.center,
        keyboardType: TextInputType.number,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.bold,
          color: AppColors.textPrimary,
        ),
        decoration: InputDecoration(
          counterText: '',
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.divider),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.divider),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.primaryRed, width: 2),
          ),
        ),
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        onChanged: (value) {
          // Trata cola de código completo (ex: colar 123456)
          if (value.length > 1) {
            final digits = value.replaceAll(RegExp(r'\D'), '');
            for (int i = 0; i < 6; i++) {
              _codigoControllers[i].text = i < digits.length ? digits[i] : '';
            }
            if (digits.length >= 6) {
              _codigoFocusNodes[5].requestFocus();
              _verificarCodigo();
            } else if (digits.isNotEmpty) {
              _codigoFocusNodes[digits.length].requestFocus();
            }
            return;
          }

          if (value.isNotEmpty && index < 5) {
            _codigoFocusNodes[index + 1].requestFocus();
          }
          if (value.isEmpty && index > 0) {
            _codigoFocusNodes[index - 1].requestFocus();
          }
          if (_codigo.length == 6) {
            _verificarCodigo();
          }
        },
      ),
    );
  }
}
