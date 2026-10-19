import 'package:autex/screens/payment/assinatura_store.dart';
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
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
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

    final ehCancelamento = s.cancelamentoAgendado || s.planoAgendadoChave == 'FREE';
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
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCardPlano(),
        const SizedBox(height: 16),
        if (_cobrancaEmAberto != null) ...[
          _buildCobrancaEmAberto(_cobrancaEmAberto!),
          const SizedBox(height: 16),
        ],
        _buildAcoes(),
        const SizedBox(height: 28),
        if (_historico.isNotEmpty) _buildHistorico(),
      ],
    );
  }

  /// A cobrança pendente mais recente, se houver — é o boleto que o cliente
  /// "perdeu" ao fechar o app.
  ItemHistorico? get _cobrancaEmAberto {
    for (final p in _historico) {
      if (p.pendente && p.urlComprovante != null) return p;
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
        ],
      ),
    );
  }

  Widget _buildCardPlano() {
    final s = _status!;
    final dias = s.proximoVencimento?.difference(DateTime.now()).inDays;
    final vencido = !s.temAcesso;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: vencido ? AppColors.primaryRed : AppColors.divider,
          width: vencido ? 2 : 1,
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
          if (s.metodoPagamento != null)
            _linha(
              s.metodoPagamento!.icone,
              s.trocaMetodoAgendada ? 'Pagamento atual' : 'Pagamento',
              s.metodoPagamento == MetodoPagamento.cartao && s.cartao != null
                  ? s.cartao!.descricao
                  : s.metodoPagamento!.label,
            ),
          if (s.trocaMetodoAgendada)
            _linha(
              s.metodoPagamentoAgendado!.icone,
              'A partir de ${_data(s.proximoVencimento)}',
              s.metodoPagamentoAgendado!.label,
            ),

          if (s.isDowngradeAgendado) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.schedule,
              s.planoAgendadoChave == 'FREE'
                  ? 'Cancelamento agendado. Seu acesso continua até ${_data(s.proximoVencimento)}. A partir dessa data, sua conta passará para o plano Free.'
                  : 'Sua mudança para o plano ${s.planoAgendadoNome ?? s.planoAgendadoChave} está agendada para ${_data(s.proximoVencimento)}.',
            ),
          ] else if (s.cancelamentoAgendado) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.info_outline,
              'Cancelamento agendado. Seu acesso continua até '
              '${_data(s.proximoVencimento)}. A partir dessa data, sua conta passará para o plano Free.',
            ),
          ] else if (s.trocaMetodoAgendada) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.swap_horiz,
              s.metodoPagamentoAgendado == MetodoPagamento.boleto
                  ? 'Troca para boleto agendada. Seu acesso continua até '
                      '${_data(s.proximoVencimento)}; a partir daí a renovação '
                      'não é mais automática e o boleto precisa ser pago para '
                      'manter o acesso.'
                  : 'Troca para cartão agendada. A partir de '
                      '${_data(s.proximoVencimento)} a renovação será automática.',
            ),
          ] else if (s.planoChave == 'FREE') ...[
            // Plano gratuito não expira
          ] else if (vencido) ...[
            const SizedBox(height: 16),
            _aviso(Icons.error_outline, 'Sua assinatura venceu.', erro: true),
          ] else if (dias != null && dias <= 7 && _naoRenovaSozinho) ...[
            const SizedBox(height: 16),
            _aviso(
              Icons.schedule,
              dias <= 0
                  ? 'Vence hoje. Renove para não perder o acesso.'
                  : 'Vence em $dias dia${dias == 1 ? '' : 's'}. '
                      'Renove para não perder o acesso.',
            ),
          ],
        ],

      ),
    );
  }

  /// Cartão recorrente se renova sozinho — avisar nesse caso só geraria
  /// dúvida ("preciso fazer algo?"). Considera a troca agendada: quem vai
  /// para o boleto precisa renovar; quem vai para o cartão, não.
  bool get _naoRenovaSozinho => !_status!.renovaAutomaticamente;

  Widget _buildTagStatus(StatusPagamento s) {
    final (texto, cor) = switch (s.status) {
      StatusAssinatura.ativa when s.temAcesso => (s.planoChave == 'FREE' ? 'Gratuito' : 'Ativa', const Color(0xFF2E7D32)),
      StatusAssinatura.pendente => ('Aguardando', const Color(0xFFF9A825)),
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

  /// Boleto ou Pix ainda não pago — o link que o cliente perde ao fechar o app.
  Widget _buildCobrancaEmAberto(ItemHistorico p) {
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
          Text(
            '${p.metodoPagamento?.label ?? 'Cobrança'} em aberto · ${_moeda(p.valorCentavos)}',
            style: const TextStyle(
                fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          const Text('O acesso libera assim que o pagamento for confirmado.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _abrir(p.urlComprovante!),
            icon: const Icon(Icons.open_in_new, size: 18, color: AppColors.primaryRed),
            label: Text(
              p.metodoPagamento == MetodoPagamento.boleto
                  ? 'Abrir boleto'
                  : 'Abrir cobrança',
              style: const TextStyle(color: AppColors.primaryRed),
            ),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.primaryRed),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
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

    final podeRenovar = _naoRenovaSozinho && s.status != StatusAssinatura.pendente && s.planoChave != 'FREE';
    final podeCancelar = s.temAcesso && s.planoChave != 'FREE' && !s.cancelamentoAgendado && !s.isDowngradeAgendado;
    final podeGerenciarPagamento = TrocaPagamentoFlow.podeGerenciar(s) && s.planoChave != 'FREE';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.isDowngradeAgendado || s.cancelamentoAgendado) ...[
          _botaoSecundario(
            icone: Icons.cancel_schedule_send_outlined,
            texto: s.cancelamentoAgendado || s.planoAgendadoChave == 'FREE'
                ? 'Cancelar cancelamento (manter plano)'
                : 'Cancelar mudança de plano',
            onPressed: _cancelarTrocaAgendada,
          ),
          const SizedBox(height: 10),
        ],
        if (podeRenovar)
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
        if (podeGerenciarPagamento) ...[
          _botaoSecundario(
            icone: Icons.account_balance_wallet_outlined,
            texto: 'Gerenciar forma de pagamento',
            onPressed: _gerenciarPagamento,
          ),
          const SizedBox(height: 10),
        ],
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

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_moeda(p.valorCentavos),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                const SizedBox(height: 2),
                Text(
                  '${p.metodoPagamento?.label ?? '—'} · '
                  '${_data(p.pagoEm ?? p.criadoEm)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          Text(p.status.rotulo,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cor)),
        ],
      ),
    );
  }
}