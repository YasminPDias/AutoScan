import 'dart:async';
import 'dart:convert';
import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/payment/pagamento_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_colors.dart';

/// Tela de acompanhamento do pagamento ("Aguardando Pagamento").
///
/// Implementa as Seções 14.5 a 14.9 do Guia Front-end:
/// - Exibição de QR Code e Copia e Cola integral (14.5)
/// - Contador decrescente com expiração de pix.expiraEm (14.6)
/// - Polling a cada 3 segundos com encerramento em status definitivo (14.7)
/// - Confirmação somente com status == ATIVA e temAcesso == true (14.8)
/// - Cancelamento e abandono de cobrança via DELETE /pagamentos/pendente (14.9)
class AguardandoPagamentoScreen extends StatefulWidget {
  const AguardandoPagamentoScreen({
    super.key,
    required this.resultado,
    this.empresaId,
    this.dataVencimentoAtual,
  });

  final ResultadoAssinatura resultado;
  final String? empresaId;

  /// Data de vencimento atual para casos de renovação (Seção 14.10)
  final DateTime? dataVencimentoAtual;

  @override
  State<AguardandoPagamentoScreen> createState() => _AguardandoPagamentoScreenState();
}

class _AguardandoPagamentoScreenState extends State<AguardandoPagamentoScreen> {
  Timer? _polling;
  Timer? _contador;
  Duration? _restante;
  bool _verificando = false;
  bool _copiado = false;
  bool _abandonando = false;
  bool _expirado = false;
  bool _falhou = false;
  String? _mensagemFalha;

  ResultadoAssinatura get r => widget.resultado;
  bool get _ehPix => r.metodoPagamento == MetodoPagamento.pix;
  bool get _ehCartao => r.metodoPagamento == MetodoPagamento.cartao;
  bool get _ehBoleto => r.metodoPagamento == MetodoPagamento.boleto;

  @override
  void initState() {
    super.initState();
    _iniciarContador();
    _iniciarPolling();
  }

  @override
  void dispose() {
    _pararTimers();
    super.dispose();
  }

  void _pararTimers() {
    _polling?.cancel();
    _polling = null;
    _contador?.cancel();
    _contador = null;
  }

  /// 14.6 Expiração: usa pix.expiraEm como fonte do contador
  void _iniciarContador() {
    final expira = r.expiraEm;
    if (expira == null) return;

    void tick() {
      final agora = DateTime.now();
      final diferenca = expira.difference(agora);
      if (!mounted) return;

      if (diferenca.isNegative || diferenca.inSeconds <= 0) {
        setState(() {
          _restante = Duration.zero;
          _expirado = true;
        });
        // 14.6: Quando o contador chegar a zero, interrompa o polling
        _pararTimers();
      } else {
        setState(() {
          _restante = diferenca;
          _expirado = false;
        });
      }
    }

    tick();
    _contador = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  /// 14.7 Polling: consulte a cada 3 segundos enquanto o PIX/Cartão estiver pendente
  void _iniciarPolling() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _verificar(silencioso: true);
    });
    final intervalo = (_ehPix || _ehCartao)
        ? const Duration(seconds: 3)
        : const Duration(seconds: 15);
    _polling = Timer.periodic(intervalo, (_) => _verificar(silencioso: true));
  }

  /// Consulta de status do pagamento (GET /pagamentos/status)
  Future<void> _verificar({bool silencioso = false}) async {
    if (_verificando || _expirado || _falhou) return;
    _verificando = true;

    try {
      final token = await AuthStorage.getToken();
      if (token == null || !mounted) {
        // Erro de autenticação definitivo: para o timer
        _pararTimers();
        return;
      }

      final res = await PagamentoService.consultarStatus(
        token: token,
        empresaId: widget.empresaId,
      );
      if (!mounted) return;

      if (res['success'] == true) {
        final status = res['status'] as StatusPagamento;

        // 14.8: Considere o pagamento confirmado somente quando data.status === 'ATIVA' && data.temAcesso === true
        final pagoConfirmado = status.status == StatusAssinatura.ativa && status.temAcesso;
        final empresaPronta = widget.empresaId == null || status.empresaStatus == 'ATIVA';

        if (pagoConfirmado && empresaPronta) {
          final sincronizado = await AuthStorage.atualizarUsuarioDoServidor();
          if (!sincronizado) {
            return;
          }
          if (widget.empresaId != null) {
            final contextoAtivo = await AuthStorage.temContextoEmpresarialAtivo();
            if (!contextoAtivo) {
              return;
            }
          }
          _pararTimers();
          if (mounted) {
            Navigator.pop(context, true);
          }
          return;
        }

        // 14.7: CANCELADA / INADIMPLENTE interrompe o polling e solicita nova tentativa
        if (status.status == StatusAssinatura.cancelada ||
            status.status == StatusAssinatura.inadimplente) {
          _pararTimers();
          setState(() {
            _falhou = true;
            _mensagemFalha = status.status == StatusAssinatura.cancelada
                ? 'Esta cobrança foi cancelada.'
                : 'Pagamento não concluído ou vencido.';
          });
          return;
        }

        if (!silencioso) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                _ehCartao
                    ? 'Assinatura ainda em processamento. Aguarde alguns instantes e tente novamente.'
                    : 'Pagamento ainda não identificado. Aguardando confirmação do banco...',
              ),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
            ),
          );
        }
      }
    } catch (_) {
      // 14.7: Uma falha temporária de rede não significa que o pagamento falhou.
    } finally {
      if (mounted) {
        setState(() => _verificando = false);
      }
    }
  }

  /// 14.5: Copia o código copia-e-cola integralmente
  Future<void> _copiar(String texto) async {
    await Clipboard.setData(ClipboardData(text: texto));
    if (!mounted) return;
    setState(() => _copiado = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Código PIX copiado! Cole no aplicativo do seu banco.'),
        backgroundColor: Color(0xFF2E7D32),
        behavior: SnackBarBehavior.floating,
      ),
    );
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _copiado = false);
    });
  }

  /// 14.9 Abandonar cobrança (DELETE /pagamentos/pendente)
  Future<void> _abandonarCobranca() async {
    if (_abandonando) return;

    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Escolher outro método?'),
        content: const Text(
          'Deseja cancelar esta cobrança PIX para selecionar outra forma de pagamento?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Continuar no PIX', style: TextStyle(color: AppColors.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryRed),
            child: const Text('Cancelar PIX', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmar != true || !mounted) return;

    setState(() => _abandonando = true);

    try {
      final token = await AuthStorage.getToken();
      if (token == null) return;

      final res = await PagamentoService.cancelarPendente(
        token: token,
        empresaId: widget.empresaId,
      );

      if (!mounted) return;

      // 14.9: Se retornar PAGAMENTO_JA_CONFIRMADO, não trate como cancelamento:
      // consulte o status novamente e mantenha a cobrança em acompanhamento.
      if (res['codigo'] == 'PAGAMENTO_JA_CONFIRMADO') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Seu pagamento foi confirmado no banco! Atualizando...'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        setState(() => _abandonando = false);
        await _verificar(silencioso: false);
        return;
      }

      if (res['success'] == true) {
        // Sucesso: pare o polling, limpe e retorne à seleção de método
        _pararTimers();
        Navigator.pop(context, 'cancelado');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Não foi possível cancelar a cobrança'),
            backgroundColor: AppColors.primaryRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _abandonando = false);
      }
    }
  }

  Future<void> _abrirLink(String url) async {
    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Não foi possível abrir o link do documento.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatarRestante(Duration d) {
    if (d.inHours >= 24) return 'Vence em ${d.inDays} dia${d.inDays > 1 ? 's' : ''}';
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return d.inHours > 0 ? 'Expira em $h:$m:$s' : 'Expira em $m:$s';
  }

  String _formatarData(DateTime d) {
    final dia = d.day.toString().padLeft(2, '0');
    final mes = d.month.toString().padLeft(2, '0');
    final ano = d.year;
    return '$dia/$mes/$ano';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_abandonando,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: Text(
            _ehPix
                ? 'Pagamento via PIX'
                : (_ehCartao ? 'Confirmando Pagamento' : 'Aguardando Pagamento'),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context, false),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildCabecalho(),
                  const SizedBox(height: 20),
                  if (_expirado)
                    _buildExpirado()
                  else if (_falhou)
                    _buildFalha()
                  else
                    ..._buildConteudoAtivo(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCabecalho() {
    final IconData icone;
    final Color cor;
    final String titulo;
    final String? subtitulo;

    if (_expirado) {
      icone = Icons.timer_off_outlined;
      cor = AppColors.primaryRed;
      titulo = 'Esta cobrança expirou';
      subtitulo = 'O prazo de validade deste PIX encerrou. Gere uma nova cobrança.';
    } else if (_falhou) {
      icone = Icons.cancel_outlined;
      cor = AppColors.primaryRed;
      titulo = _mensagemFalha ?? 'Cobrança não concluída';
      subtitulo = 'Gere uma nova cobrança ou escolha outra forma de pagamento.';
    } else if (_ehCartao) {
      icone = Icons.credit_card_rounded;
      cor = AppColors.primaryRed;
      titulo = 'Confirmando pagamento no cartão';
      subtitulo =
          'Estamos sincronizando a ativação da sua assinatura. Isso leva apenas alguns instantes.';
    } else {
      icone = _ehPix ? Icons.pix_rounded : Icons.schedule_rounded;
      cor = const Color(0xFF00BFA5);
      titulo = _ehPix ? 'Pague com PIX para liberar na hora' : 'Falta pagar o boleto';
      subtitulo = _ehPix
          ? 'O acesso é liberado automaticamente em poucos segundos após o pagamento.'
          : 'Boletos compensam em até 2 dias úteis.';
    }

    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: cor.withValues(alpha: 0.12),
              child: Icon(icone, color: cor, size: 30),
            ),
            const SizedBox(height: 14),
            Text(
              titulo,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitulo,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4),
            ),
            // 14.10 Banner de Renovação
            if (widget.dataVencimentoAtual != null && !_expirado && !_falhou) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFA5D6A7)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_outline, color: Color(0xFF2E7D32), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Seu acesso continua ativo até ${_formatarData(widget.dataVencimentoAtual!)}.\n'
                        'Pague este PIX para adicionar o próximo período.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF1B5E20),
                          fontWeight: FontWeight.w500,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // 14.6 Contador de expiração
            if (!_expirado && !_falhou && _restante != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.hourglass_top_rounded, size: 16, color: Colors.amber.shade900),
                    const SizedBox(width: 6),
                    Text(
                      _formatarRestante(_restante!),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildExpirado() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context, 'expirado'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryRed,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text(
            'Gerar nova cobrança',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Voltar', style: TextStyle(color: AppColors.textSecondary)),
        ),
      ],
    );
  }

  Widget _buildFalha() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context, 'falhou'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryRed,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text(
            'Tentar novamente',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Voltar', style: TextStyle(color: AppColors.textSecondary)),
        ),
      ],
    );
  }

  List<Widget> _buildConteudoAtivo() {
    final codigo = _ehPix ? r.pix?.copiaECola : r.boleto?.linhaDigitavel;
    final qrUrl = _ehPix ? r.pix?.qrCodeUrl : null;
    final link = r.linkCobranca;

    return [
      // 14.5: 1. QR Code
      if (_ehPix && qrUrl != null && qrUrl.isNotEmpty) ...[
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.divider),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              const Text(
                'Aponte a câmera do celular para pagar',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.divider),
                ),
                child: _buildQrCodeImage(qrUrl),
              ),
              const SizedBox(height: 12),
              const Text(
                'Ou copie o código copia-e-cola abaixo:',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],

      // 14.5: 2. Código copia-e-cola exibido integralmente
      if (codigo != null && codigo.isNotEmpty) ...[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: AppColors.divider),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _ehPix ? 'PIX Copia e Cola' : 'Linha digitável',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const Text(
                    'Código integral',
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8F9FA),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.divider),
                ),
                child: SelectableText(
                  codigo,
                  style: const TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    height: 1.4,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 14.5: 3. Botão para copiar com feedback
        ElevatedButton.icon(
          onPressed: () => _copiar(codigo),
          icon: Icon(_copiado ? Icons.check_circle : Icons.copy_rounded, color: Colors.white),
          label: Text(
            _copiado ? 'Código PIX copiado!' : 'Copiar código PIX',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: _copiado ? const Color(0xFF2E7D32) : const Color(0xFF00BFA5),
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            elevation: 1,
          ),
        ),
      ],

      // 14.5: 5. Instruções de pagamento (somente PIX)
      if (_ehPix) ...[
        const SizedBox(height: 20),
        _buildInstrucoes(),
      ],

      if ((_ehPix || _ehBoleto) && link != null && link.isNotEmpty) ...[
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _abrirLink(link),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text(_ehPix ? 'Abrir instruções completas' : 'Abrir boleto em PDF'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.textPrimary,
            side: const BorderSide(color: AppColors.divider),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],

      // 14.5: 7. Status atual e indicador de polling
      const SizedBox(height: 24),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.divider),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _ehPix ? const Color(0xFF00BFA5) : AppColors.primaryRed,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  _ehPix
                      ? 'Consultando compensação automaticamente...'
                      : (_ehCartao
                          ? 'Sincronizando ativação da sua assinatura...'
                          : 'Aguardando compensação bancária...'),
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _verificando ? null : () => _verificar(silencioso: false),
              child: _verificando
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      _ehCartao
                          ? 'Verificar ativação agora'
                          : 'Já realizei o pagamento — verificar agora',
                      style: const TextStyle(
                        color: AppColors.primaryRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ],
        ),
      ),

      // 14.5: 6. Botão para abandonar a cobrança (14.9 - apenas PIX)
      if (_ehPix) ...[
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: _abandonando ? null : _abandonarCobranca,
          icon: _abandonando
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.swap_horiz_rounded, size: 18, color: AppColors.textSecondary),
          label: const Text(
            'Escolher outro método de pagamento',
            style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w500),
          ),
        ),
      ],

      const SizedBox(height: 4),
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(
          _ehCartao ? 'Voltar' : 'Continuar e pagar depois',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
      ),
    ];
  }

  Widget _buildQrCodeImage(String url) {
    if (url.startsWith('data:image')) {
      try {
        final bytes = base64Decode(url.split(',').last);
        return Image.memory(
          bytes,
          width: 200,
          height: 200,
          fit: BoxFit.contain,
        );
      } catch (_) {}
    }

    return Image.network(
      url,
      width: 200,
      height: 200,
      fit: BoxFit.contain,
      loadingBuilder: (ctx, child, progress) {
        if (progress == null) return child;
        return const SizedBox(
          width: 200,
          height: 200,
          child: Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Color(0xFF00BFA5),
            ),
          ),
        );
      },
      errorBuilder: (ctx, error, stack) => const SizedBox(
        width: 200,
        height: 200,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.qr_code_2_rounded, size: 64, color: AppColors.textSecondary),
              SizedBox(height: 8),
              Text(
                'Código QR indisponível\nUse o Copia e Cola abaixo',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInstrucoes() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Como pagar:',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          _itemInstrucao('1', 'Abra o app do seu banco ou carteira digital'),
          const SizedBox(height: 8),
          _itemInstrucao('2', 'Escolha a opção PIX > Pagar com QR Code ou Copia e Cola'),
          const SizedBox(height: 8),
          _itemInstrucao('3', 'Cole o código ou aponte a câmera para a imagem'),
          const SizedBox(height: 8),
          _itemInstrucao('4', 'Confirme as informações e conclua o pagamento'),
        ],
      ),
    );
  }

  Widget _itemInstrucao(String passo, String texto) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 10,
          backgroundColor: AppColors.primaryRed.withValues(alpha: 0.1),
          child: Text(
            passo,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppColors.primaryRed,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            texto,
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.3),
          ),
        ),
      ],
    );
  }
}