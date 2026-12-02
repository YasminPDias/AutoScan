import 'dart:async';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/services/payment/apple_iap_service.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:autex/models/item_historico.dart';
import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/renovacao_screen.dart';
import 'package:autex/screens/payment/troca_pagamento_flow.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/services/payment/pagamento_service.dart';
import 'package:autex/theme/app_colors.dart';

/// Área do cliente: plano atual, vencimento, cobrança em aberto e histórico.
///
/// Resolve sozinho o que hoje viraria ticket de suporte — "quando vence?",
/// "como cancelo?", "perdi meu boleto".
class MinhaAssinaturaScreen extends StatefulWidget {
  const MinhaAssinaturaScreen({super.key, this.empresaId});

  final String? empresaId;

  @override
  State<MinhaAssinaturaScreen> createState() => _MinhaAssinaturaScreenState();
}

class _MinhaAssinaturaScreenState extends State<MinhaAssinaturaScreen> {
  StatusPagamento? _status;
  List<ItemHistorico> _historico = [];
  bool _carregando = true;
  bool _verificandoPix = false;
  bool _restaurandoApple = false;
  Timer? _pollingPix;
  StreamSubscription<ResultadoIap>? _iapSub;
  String? _erro;

  @override
  void initState() {
    super.initState();
    if (AppleIapService.suportado) {
      _iapSub = AppleIapService.instancia.eventos.listen(_onEventoIap);
    }
    _carregar();
  }

  @override
  void dispose() {
    _pollingPix?.cancel();
    _pollingPix = null;
    _iapSub?.cancel();
    _iapSub = null;
    super.dispose();
  }

  void _onEventoIap(ResultadoIap evento) {
    if (!mounted) return;
    if (evento.evento == EventoIap.processando) return;

    final veioDeRestauracao = _restaurandoApple;
    if (veioDeRestauracao) {
      setState(() => _restaurandoApple = false);
    } else {
      // Renovação em segundo plano: recarrega silenciosamente sem abrir avisos.
      if (evento.evento == EventoIap.ativado || evento.evento == EventoIap.inativo) {
        _carregar();
      }
      return;
    }

    switch (evento.evento) {
      case EventoIap.ativado:
        _carregar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Assinatura restaurada com sucesso!'),
            backgroundColor: Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
          ),
        );
      case EventoIap.nadaARestaurar:
      case EventoIap.inativo:
        _carregar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nenhuma assinatura ativa encontrada para restaurar.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      case EventoIap.aguardandoAprovacao:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Compra aguardando aprovação do responsável.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      case EventoIap.erro:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              evento.mensagem ?? 'Não foi possível restaurar as compras.',
            ),
            backgroundColor: AppColors.primaryRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      case EventoIap.cancelado:
      case EventoIap.processando:
        break;
    }
  }

  Future<void> _restaurarComprasApple() async {
    if (_restaurandoApple) return;
    setState(() => _restaurandoApple = true);
    await AppleIapService.instancia.restaurar();
  }

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });

    final token = await AuthStorage.getToken();
    if (!mounted) return;
    if (token == null) {
      Navigator.pushReplacementNamed(context, '/login');
      return;
    }

    final empId = widget.empresaId ?? await AuthStorage.getEmpresaId();

    final resStatus = await PagamentoService.consultarStatus(
      token: token,
      empresaId: empId,
    );
    final resHist = await PagamentoService.historico(
      token: token,
      empresaId: empId,
    );
    if (!mounted) return;

    setState(() {
      _carregando = false;
      if (resStatus['success'] == true) {
        _status = resStatus['status'] as StatusPagamento;
      } else {
        _erro = resStatus['message']?.toString();
      }
      // Histórico é complementar: se falhar, a tela ainda serve para ver o
      // plano e cancelar.
      if (resHist['success'] == true) {
        _historico = resHist['pagamentos'] as List<ItemHistorico>;
      }
    });

    _gerenciarPollingPix();
  }

  /// 14.7 Polling para PIX/cobrança pendente: monitora a cada 3s até compensar
  void _gerenciarPollingPix() {
    _pollingPix?.cancel();
    _pollingPix = null;

    final pendente = _status?.status == StatusAssinatura.pendente ||
        _cobrancaEmAberto?.pendente == true;

    if (pendente && mounted) {
      _pollingPix = Timer.periodic(const Duration(seconds: 3), (_) => _pollingVerificar());
    }
  }

  Future<void> _pollingVerificar() async {
    if (_verificandoPix || !mounted) return;
    _verificandoPix = true;
    try {
      final token = await AuthStorage.getToken();
      if (token == null || !mounted) return;
      final empId = widget.empresaId ?? await AuthStorage.getEmpresaId();
      final res = await PagamentoService.consultarStatus(token: token, empresaId: empId);
      if (!mounted) return;
      if (res['success'] == true) {
        final st = res['status'] as StatusPagamento;
        final pagoConfirmado = st.status == StatusAssinatura.ativa && st.temAcesso;
        final empresaPronta = empId == null || st.empresaStatus == 'ATIVA';
        if (pagoConfirmado && empresaPronta) {
          final sincronizado = await AuthStorage.atualizarUsuarioDoServidor();
          if (!sincronizado) {
            return;
          }
          if (empId != null) {
            final contextoAtivo = await AuthStorage.temContextoEmpresarialAtivo();
            if (!contextoAtivo) {
              return;
            }
          }
          _pollingPix?.cancel();
          _pollingPix = null;
          await AssinaturaStore.instancia.recarregar(empresaId: empId);
          await _carregar();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Row(
                  children: [
                    Icon(Icons.check_circle, color: Colors.white),
                    SizedBox(width: 8),
                    Expanded(child: Text('Pagamento PIX confirmado com sucesso! Seu acesso está liberado.')),
                  ],
                ),
                backgroundColor: Color(0xFF2E7D32),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        }
      }
    } finally {
      if (mounted) _verificandoPix = false;
    }
  }

  Future<void> _verificarStatusManual() async {
    setState(() => _verificandoPix = true);
    await _carregar();
    if (!mounted) return;
    setState(() => _verificandoPix = false);
    if (_status?.status == StatusAssinatura.ativa && _status?.temAcesso == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Assinatura ativa e confirmada!'),
          backgroundColor: Color(0xFF2E7D32),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pagamento ainda em processamento. Aguardando compensação do banco...'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _abandonarPendente() async {
    final s = _status;
    if (s == null) return;
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Trocar forma de pagamento?'),
        content: const Text(
          'Deseja cancelar esta cobrança pendente para tentar novamente com outro método de pagamento?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancelar e trocar',
                style: TextStyle(color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (confirmou != true || !mounted) return;

    final token = await AuthStorage.getToken();
    if (token == null || !mounted) return;

    final empId = widget.empresaId ?? s.empresaId ?? await AuthStorage.getEmpresaId();
    final res = await PagamentoService.cancelarPendente(
      token: token,
      empresaId: s.origem == 'EMPRESA' ? empId : null,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      await AssinaturaStore.instancia.recarregar(empresaId: s.origem == 'EMPRESA' ? empId : null);
      await _carregar();
      if (mounted) {
        Navigator.pushNamed(context, '/plans');
      }
    } else if (res['codigo'] == 'PAGAMENTO_JA_CONFIRMADO') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('O pagamento acabou de ser confirmado!'),
          backgroundColor: Color(0xFF2E7D32),
        ),
      );
      await _carregar();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Não foi possível cancelar a cobrança pendente'),
          backgroundColor: AppColors.primaryRed,
        ),
      );
    }
  }

  // ─────────────────────────── Ações ───────────────────────────

  Future<void> _cancelar() async {
    final s = _status;
    if (s == null) return;

    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancelar assinatura?'),
        content: Text(
          s.origem == 'EMPRESA'
              ? 'Você mantém o acesso pago até ${_data(s.proximoVencimento)}. '
                  'Depois dessa data a assinatura não será renovada, a empresa e os funcionários '
                  'serão desativados, sua conta passará para o plano Free e seus diagnósticos '
                  'continuarão preservados.'
              : 'Você mantém o acesso pago até ${_data(s.proximoVencimento)}. '
                  'Depois dessa data a assinatura não será renovada e sua conta passará para o plano Free '
                  '(seus diagnósticos continuarão preservados).',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Manter assinatura',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancelar assinatura',
                style: TextStyle(
                    color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );

    if (confirmou != true || !mounted) return;

    final token = await AuthStorage.getToken();
    if (!mounted || token == null) return;

    final empId = widget.empresaId ?? s.empresaId ?? await AuthStorage.getEmpresaId();

    final res = await PagamentoService.cancelar(
      token: token,
      empresaId: s.origem == 'EMPRESA' ? empId : null,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      await AssinaturaStore.instancia.recarregar(empresaId: s.origem == 'EMPRESA' ? empId : null);
      if (mounted) await _carregar();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cancelamento agendado. Seu acesso continua até o próximo vencimento.'),
            backgroundColor: Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Não foi possível cancelar'),
          backgroundColor: AppColors.primaryRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _renovar() async {
    final renovou = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => RenovacaoScreen(empresaId: widget.empresaId),
      ),
    );
    if (renovou == true && mounted) await _carregar();
  }

  Future<void> _cancelarTrocaAgendada() async {
    final s = _status;
    if (s == null) return;

    final ehCancelamento = s.cancelamentoEfetivo || s.planoAgendadoChave == 'FREE';
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ehCancelamento ? 'Manter assinatura atual?' : 'Cancelar mudança de plano?'),
        content: Text(
          ehCancelamento
              ? 'Deseja desistir do cancelamento e continuar com a assinatura do plano ${s.planoNome ?? s.planoChave}?'
              : 'Deseja cancelar o agendamento de mudança para o plano '
                  '${s.planoAgendadoNome ?? s.planoAgendadoChave}?\n\n'
                  'Sua assinatura continuará sendo ${s.planoNome ?? s.planoChave}${s.origem == 'EMPRESA' ? ' e a empresa permanecerá ativa.' : '.'}',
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
            child: Text(ehCancelamento ? 'Manter assinatura' : 'Confirmar cancelamento',
                style: const TextStyle(
                    color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );

    if (confirmou != true || !mounted) return;

    final token = await AuthStorage.getToken();
    if (!mounted || token == null) return;

    final empId = widget.empresaId ?? s.empresaId ?? await AuthStorage.getEmpresaId();

    final res = await PagamentoService.cancelarTroca(
      token: token,
      empresaId: s.origem == 'EMPRESA' ? empId : null,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      await AssinaturaStore.instancia.recarregar(empresaId: s.origem == 'EMPRESA' ? empId : null);
      if (mounted) await _carregar();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ehCancelamento ? 'Cancelamento revertido com sucesso.' : 'Mudança de plano cancelada com sucesso.'),
            backgroundColor: const Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Não foi possível cancelar o agendamento.'),
          backgroundColor: AppColors.primaryRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }


  Future<void> _gerenciarPagamento() async {
    final s = _status;
    if (s == null) return;
    await TrocaPagamentoFlow.gerenciar(
      context,
      status: s,
      empresaId: widget.empresaId,
    );
    // Recarrega mesmo em erro: TROCA_PENDENTE/METODO_JA_ATIVO indicam que o
    // estado exibido estava desatualizado.
    if (mounted) await _carregar();
  }

  Future<void> _abrir(String url) async {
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
        content: Text('Não foi possível abrir o link.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ─────────────────────────── Helpers ───────────────────────────

  String _moeda(int centavos) =>
      'R\$ ${(centavos / 100).toStringAsFixed(2).replaceAll('.', ',')}';

  String _data(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  // ─────────────────────────── Build ───────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Minha assinatura'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _carregando ? null : _carregar,
          ),
        ],
      ),
      body: _carregando
          ? const Center(child: CircularProgressIndicator(color: AppColors.primaryRed))
          : RefreshIndicator(
              onRefresh: _carregar,
              color: AppColors.primaryRed,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: _buildConteudo(),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildConteudo() {
    if (_erro != null) return _buildErro();
    if (_status == null || _status!.status == StatusAssinatura.desconhecido) {
      return _buildSemAssinatura();
    }

    final esconderCobrancaExterna =
        AppleIapService.suportado && !_status!.isApple;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCardPlano(),
        const SizedBox(height: 16),
        if (_temCobrancaPendente && !esconderCobrancaExterna) ...[
          _buildCobrancaPendente(),
          const SizedBox(height: 16),
        ],
        _buildAcoes(),
        const SizedBox(height: 28),
        if (_historico.isNotEmpty) _buildHistorico(),
      ],
    );
  }

  bool get _temCobrancaPendente =>
      _status?.status == StatusAssinatura.pendente || _cobrancaEmAberto != null;

  /// A cobrança pendente mais recente, se houver.
  ItemHistorico? get _cobrancaEmAberto {
    for (final p in _historico) {
      if (p.pendente) return p;
    }
    return null;
  }

  Widget _buildErro() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60),
      child: Column(
        children: [
          const Icon(Icons.error_outline, color: AppColors.primaryRed, size: 48),
          const SizedBox(height: 16),
          Text(_erro!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: _carregar,
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryRed),
            child: const Text('Tentar novamente', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildSemAssinatura() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60),
      child: Column(
        children: [
          const Icon(Icons.workspace_premium_outlined,
              color: AppColors.textSecondary, size: 48),
          const SizedBox(height: 16),
          const Text('Você ainda não tem uma assinatura',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary)),
          const SizedBox(height: 8),
          const Text('Escolha um plano para liberar todos os recursos.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: () => Navigator.pushNamed(context, '/plans'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryRed,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Ver planos',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
          if (AppleIapService.suportado) ...[
            const SizedBox(height: 12),
            TextButton(
              onPressed: _restaurandoApple ? null : _restaurarComprasApple,
              child: Text(
                _restaurandoApple ? 'Restaurando...' : 'Restaurar compras',
                style: const TextStyle(
                  color: AppColors.primaryRed,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCardPlano() {
    final s = _status!;
    final dias = s.proximoVencimento?.difference(DateTime.now()).inDays;
    final pendente = s.status == StatusAssinatura.pendente;
    final vencido = !s.temAcesso && !pendente;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: vencido
              ? AppColors.primaryRed
              : (pendente ? const Color(0xFFF9A825) : AppColors.divider),
          width: vencido || pendente ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.planoChave ?? 'Assinatura',
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary),
                ),
              ),
              _buildTagStatus(s),
            ],
          ),
          const SizedBox(height: 20),
          _linha(Icons.event, 'Vencimento', _data(s.proximoVencimento)),
          if (s.isApple)
            _linha(Icons.apple, 'Pagamento', 'Apple')
          else if (s.metodoPagamento != null)
            _linha(
              s.metodoPagamento!.icone,
              s.trocaMetodoAgendada ? 'Pagamento atual' : 'Pagamento',
              s.metodoPagamento == MetodoPagamento.cartao && s.cartao != null
                  ? s.cartao!.descricao
                  : s.metodoPagamento!.label,
            ),
          if (!s.isApple &&
              s.metodoPagamento == MetodoPagamento.pix &&
              s.status == StatusAssinatura.ativa)
            _linha(Icons.autorenew, 'Renovação', 'Manual via PIX'),
          if (!s.isApple && s.trocaMetodoAgendada)
            _linha(
              s.metodoPagamentoAgendado!.icone,
              'A partir de ${_data(s.proximoVencimento)}',
              s.metodoPagamentoAgendado!.label,
            ),

          if (s.temAcesso && s.isDowngradeAgendado) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.schedule,
              s.planoAgendadoChave == 'FREE'
                  ? 'Cancelamento agendado. Acesso até ${_data(s.proximoVencimento)}.'
                  : 'Sua mudança para o plano ${s.planoAgendadoNome ?? s.planoAgendadoChave} está agendada para ${_data(s.proximoVencimento)}.',
            ),
          ] else if (s.temAcesso && s.cancelamentoEfetivo) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.info_outline,
              s.isApple
                  ? 'Cancelamento agendado. Acesso até ${_data(s.proximoVencimento)}.'
                  : 'Cancelamento agendado. Seu acesso continua até '
                      '${_data(s.proximoVencimento)}. A partir dessa data, sua conta passará para o plano Free.',
            ),
          ] else if (!s.isApple && s.trocaMetodoAgendada) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.swap_horiz,
              s.metodoPagamentoAgendado == MetodoPagamento.boleto
                  ? 'Troca para boleto agendada. Seu acesso continua até '
                      '${_data(s.proximoVencimento)}; a partir daí a renovação '
                      'não é mais automática e o boleto precisa ser pago para '
                      'manter o acesso.'
                  : s.metodoPagamentoAgendado == MetodoPagamento.pix
                      ? 'Troca para PIX agendada. A partir de '
                          '${_data(s.proximoVencimento)} a renovação não será mais automática e deverá ser paga via PIX.'
                      : 'Troca para cartão agendada. A partir de '
                          '${_data(s.proximoVencimento)} a renovação será automática.',
            ),
          ] else if (pendente && !s.isApple) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.pending_actions,
              s.metodoPagamento == MetodoPagamento.pix
                  ? 'Pagamento via PIX em processamento. O acesso é liberado automaticamente em segundos após o pagamento.'
                  : 'Aguardando confirmação do pagamento.',
            ),
          ] else if (s.planoChave == 'FREE') ...[
            // Plano gratuito não expira
          ] else if (s.isApple && s.status == StatusAssinatura.inadimplente) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.error_outline,
              'Não foi possível cobrar. Atualize sua forma de pagamento na Apple.',
              erro: true,
            ),
          ] else if (vencido) ...[
            const SizedBox(height: 16),
            _aviso(Icons.error_outline, 'Sua assinatura venceu.', erro: true),
          ] else if (!s.isApple && dias != null && dias <= 7 && _naoRenovaSozinho) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.schedule,
              AppleIapService.suportado
                  ? (dias <= 0 ? 'Vence hoje.' : 'Vence em $dias dia${dias == 1 ? '' : 's'}.')
                  : (dias <= 0
                      ? 'Vence hoje. Renove para não perder o acesso.'
                      : 'Vence em $dias dia${dias == 1 ? '' : 's'}. '
                          'Renove para não perder o acesso.'),
            ),
          ],
        ],
      ),
    );
  }

  /// Cartão recorrente se renova sozinho — avisar nesse caso só geraria
  /// dúvida ("preciso fazer algo?"). Considera a troca agendada: quem vai
  /// para o boleto/pix precisa renovar; quem vai para o cartão, não.
  bool get _naoRenovaSozinho => !_status!.renovaAutomaticamente;

  Widget _buildTagStatus(StatusPagamento s) {
    final (texto, cor) = switch (s.status) {
      StatusAssinatura.ativa when s.temAcesso => (s.planoChave == 'FREE' ? 'Gratuito' : 'Ativa', const Color(0xFF2E7D32)),
      StatusAssinatura.pendente => (s.metodoPagamento == MetodoPagamento.pix ? 'Aguardando PIX' : 'Aguardando', const Color(0xFFF9A825)),
      StatusAssinatura.inadimplente => ('Pendência', AppColors.primaryRed),
      _ => (s.planoChave == 'FREE' && s.temAcesso ? 'Gratuito' : 'Inativa', s.planoChave == 'FREE' && s.temAcesso ? const Color(0xFF2E7D32) : AppColors.textSecondary),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(texto,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cor)),
    );
  }

  Widget _linha(IconData icone, String rotulo, String valor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icone, size: 18, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Text(rotulo, style: const TextStyle(color: AppColors.textSecondary)),
          const Spacer(),
          Text(valor,
              style: const TextStyle(
                  fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        ],
      ),
    );
  }

  Widget _aviso(IconData icone, String texto, {bool erro = false}) {
    final cor = erro ? AppColors.primaryRed : const Color(0xFFF9A825);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icone, size: 18, color: cor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(texto,
                style: const TextStyle(fontSize: 13, color: AppColors.textPrimary)),
          ),
        ],
      ),
    );
  }

  /// Cobrança pendente (PIX ou Boleto) — permite reabrir o QR Code, checar status ou trocar método
  Widget _buildCobrancaPendente() {
    final p = _cobrancaEmAberto;
    final s = _status!;
    final metodo = p?.metodoPagamento ?? s.metodoPagamento ?? MetodoPagamento.pix;
    final ehPix = metodo == MetodoPagamento.pix;
    final url = p?.urlComprovante ?? s.urlFatura;
    final valor = p != null && p.valorCentavos > 0 ? _moeda(p.valorCentavos) : null;

    final titulo = ehPix
        ? (valor != null ? 'PIX em aberto · $valor' : 'PIX em aberto')
        : (valor != null ? '${metodo.label} em aberto · $valor' : '${metodo.label} em aberto');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF9A825).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF9A825).withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ehPix ? Icons.qr_code_2 : Icons.receipt_long,
                color: const Color(0xFFE65100),
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  titulo,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (_verificandoPix)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE65100)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            ehPix
                ? 'Aguardando pagamento. Se você já pagou via PIX no banco ou na página da Stripe, a liberação ocorre em poucos segundos.'
                : 'O acesso libera assim que o pagamento for confirmado pelo banco.',
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.3),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (url != null && url.isNotEmpty)
                ElevatedButton.icon(
                  onPressed: () => _abrir(url),
                  icon: Icon(
                    ehPix ? Icons.qr_code : Icons.open_in_new,
                    size: 18,
                    color: Colors.white,
                  ),
                  label: Text(
                    ehPix ? 'Ver QR Code / Pagar PIX' : 'Abrir ${metodo.label}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryRed,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _verificandoPix ? null : _verificarStatusManual,
                icon: const Icon(Icons.refresh, size: 18, color: AppColors.primaryRed),
                label: const Text('Já paguei, verificar', style: TextStyle(color: AppColors.primaryRed)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.primaryRed),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              if (s.podeGerenciar)
                TextButton(
                  onPressed: _abandonarPendente,
                  child: const Text('Trocar forma de pagamento', style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAcoes() {
    final s = _status!;

    // Funcionários não devem ver ações de cobrança (Seção 1)
    if (!s.podeGerenciar) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.divider.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Center(
          child: Text(
            'Esta assinatura é gerenciada pelo administrador da sua empresa.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
        ),
      );
    }

    if (s.isApple) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: () => _abrir(AppleIapService.urlGerenciarAssinaturaApple),
            icon: const Icon(Icons.open_in_new, size: 18, color: Colors.white),
            label: const Text(
              'Gerenciar ou cancelar na Apple',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryRed,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          if (AppleIapService.suportado) ...[
            const SizedBox(height: 10),
            _botaoSecundario(
              icone: Icons.restore,
              texto: _restaurandoApple ? 'Restaurando...' : 'Restaurar compras',
              onPressed: _restaurandoApple ? () {} : _restaurarComprasApple,
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () => Navigator.pushNamed(context, '/plans'),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.divider),
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Ver outros planos',
                style: TextStyle(color: AppColors.textPrimary)),
          ),
        ],
      );
    }

    final ehStripeNoIos = AppleIapService.suportado;
    final diasParaVencer = s.proximoVencimento?.difference(DateTime.now()).inDays;
    final janelaRenovacao = !s.temAcesso || (diasParaVencer != null && diasParaVencer <= 7);
    final podeRenovar = !ehStripeNoIos &&
        _naoRenovaSozinho &&
        janelaRenovacao &&
        s.status != StatusAssinatura.pendente &&
        s.planoChave != 'FREE';
    final podeCancelar = s.temAcesso && s.planoChave != 'FREE' && !s.cancelamentoEfetivo && !s.isDowngradeAgendado;
    final podeGerenciarPagamento =
        !ehStripeNoIos && TrocaPagamentoFlow.podeGerenciar(s) && s.planoChave != 'FREE';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!ehStripeNoIos && (s.isDowngradeAgendado || s.cancelamentoEfetivo)) ...[
          _botaoSecundario(
            icone: Icons.cancel_schedule_send_outlined,
            texto: s.cancelamentoEfetivo || s.planoAgendadoChave == 'FREE'
                ? 'Cancelar cancelamento (manter plano)'
                : 'Cancelar mudança de plano',
            onPressed: _cancelarTrocaAgendada,
          ),
          const SizedBox(height: 10),
        ],
        if (podeRenovar) ...[
          ElevatedButton(
            onPressed: _renovar,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryRed,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Renovar assinatura',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 10),
        ],
        if (podeGerenciarPagamento) ...[
          _botaoSecundario(
            icone: Icons.account_balance_wallet_outlined,
            texto: 'Gerenciar forma de pagamento',
            onPressed: _gerenciarPagamento,
          ),
          const SizedBox(height: 10),
        ],
        if (!ehStripeNoIos)
          OutlinedButton(
            onPressed: () => Navigator.pushNamed(context, '/plans'),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.divider),
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Ver outros planos',
                style: TextStyle(color: AppColors.textPrimary)),
          ),
        if (podeCancelar) ...[
          const SizedBox(height: 4),
          TextButton(
            onPressed: _cancelar,
            child: const Text('Cancelar assinatura',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
          ),
        ],
      ],
    );
  }


  Widget _botaoSecundario({
    required IconData icone,
    required String texto,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icone, size: 18, color: AppColors.primaryRed),
      label: Text(texto, style: const TextStyle(color: AppColors.textPrimary)),
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: AppColors.divider),
        padding: const EdgeInsets.symmetric(vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _buildHistorico() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Histórico de pagamentos',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary)),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.divider),
          ),
          child: Column(
            children: [
              for (var i = 0; i < _historico.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: AppColors.divider),
                _buildItemHistorico(_historico[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildItemHistorico(ItemHistorico p) {
    final cor = switch (p.status) {
      StatusItemPagamento.pago => const Color(0xFF2E7D32),
      StatusItemPagamento.pendente => const Color(0xFFF9A825),
      StatusItemPagamento.estornado => AppColors.primaryRed,
      _ => AppColors.textSecondary,
    };

    final ehPix = p.metodoPagamento == MetodoPagamento.pix;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Icon(
            p.ehApple
                ? Icons.apple
                : (ehPix
                    ? Icons.qr_code_2
                    : (p.metodoPagamento?.icone ?? Icons.payment)),
            size: 22,
            color: cor,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_moeda(p.valorCentavos),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                const SizedBox(height: 2),
                Text(
                  '${p.ehApple ? 'Apple' : (p.metodoPagamento?.label ?? '—')} · '
                  '${_data(p.pagoEm ?? p.criadoEm)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (p.pendente &&
              p.urlComprovante != null &&
              !AppleIapService.suportado) ...[
            TextButton.icon(
              onPressed: () => _abrir(p.urlComprovante!),
              icon: const Icon(Icons.open_in_new, size: 14),
              label: Text(ehPix ? 'Pagar PIX' : 'Abrir', style: const TextStyle(fontSize: 12)),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFE65100),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
            ),
            const SizedBox(width: 4),
          ],
          Text(p.status.rotulo,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cor)),
        ],
      ),
    );
  }
}