import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:flutter/material.dart';

import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/minha_assinatura_screen.dart';
import 'package:autex/services/payment/apple_iap_service.dart';
import 'package:autex/theme/app_colors.dart';

/// Resumo da assinatura no perfil, com atalho para a tela completa.
///
/// Card compacto de propósito: o perfil já é longo (avatar, dados, histórico,
/// configurações), e empilhar o painel inteiro ali enterraria o resto.
///
/// Escuta o AssinaturaStore, então reflete mudanças sem precisar recarregar
/// a tela — quem assina e volta vê o card atualizado.
class CardAssinatura extends StatelessWidget {
  const CardAssinatura({super.key, this.empresaId, this.userRole});

  final String? empresaId;
  final String? userRole;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<StatusPagamento?>(
      valueListenable: AssinaturaStore.instancia.status,
      builder: (context, status, _) {
        final ehFuncionarioPorRole = userRole?.trim().toUpperCase() == 'FUNCIONARIO_EMPRESA';
        final podeGerenciar = AssinaturaStore.instancia.podeGerenciar;
        final isFuncionario = ehFuncionarioPorRole || !podeGerenciar;

        return Card(
          margin: EdgeInsets.zero,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: isFuncionario
                ? null // Funcionário não acessa a tela de cobrança
                : () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MinhaAssinaturaScreen(empresaId: empresaId),
                      ),
                    );
                    // Pode ter cancelado ou renovado lá dentro.
                    await AssinaturaStore.instancia.recarregar(empresaId: empresaId);
                  },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: status == null ? _buildSemAssinatura() : _buildComAssinatura(status, isFuncionario),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSemAssinatura() {
    return Row(
      children: [
        const Icon(Icons.workspace_premium_outlined, color: AppColors.textSecondary),
        const SizedBox(width: 16),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Assinatura',
                  style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
              SizedBox(height: 2),
              Text('Nenhum plano ativo',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary)),
            ],
          ),
        ),
        Icon(Icons.chevron_right, size: 20, color: Colors.grey.shade400),
      ],
    );
  }

  Widget _buildComAssinatura(StatusPagamento s, bool isFuncionario) {
    final dias = s.proximoVencimento?.difference(DateTime.now()).inDays;
    final naoRenovaSozinho = !s.renovaAutomaticamente;

    final empresaSuspensaReal = s.origem == 'EMPRESA' && s.empresaStatus == 'SUSPENSA';
    final pendente = s.status == StatusAssinatura.pendente;
    final ehPix = s.metodoPagamento == MetodoPagamento.pix;
    final alerta = (!s.temAcesso && !pendente) ||
        s.cancelamentoEfetivo ||
        empresaSuspensaReal ||
        s.isDowngradeAgendado ||
        (naoRenovaSozinho && dias != null && dias <= 7);

    final (rotulo, cor) = switch (s.status) {
      StatusAssinatura.ativa when s.temAcesso => (s.planoChave == 'FREE' ? 'Gratuito' : 'Ativa', const Color(0xFF2E7D32)),
      StatusAssinatura.pendente => (ehPix ? 'Aguardando PIX' : 'Aguardando', const Color(0xFFF9A825)),
      StatusAssinatura.inadimplente => ('Pendência', AppColors.primaryRed),
      _ => (empresaSuspensaReal ? 'Suspensa' : (s.planoChave == 'FREE' && s.temAcesso ? 'Gratuito' : 'Inativa'), s.planoChave == 'FREE' && s.temAcesso ? const Color(0xFF2E7D32) : AppColors.textSecondary),
    };

    return Row(
      children: [
        Icon(
          s.isDowngradeAgendado
              ? Icons.schedule
              : (pendente
                  ? (ehPix ? Icons.qr_code_2 : Icons.pending_actions)
                  : (alerta ? Icons.error_outline : Icons.workspace_premium)),
          color: s.isDowngradeAgendado
              ? const Color(0xFFF57F17)
              : (pendente
                  ? const Color(0xFFF57F17)
                  : (alerta ? AppColors.primaryRed : AppColors.primaryRed)),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    s.planoChave ?? s.planoNome ?? 'Assinatura',
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: cor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(rotulo,
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold, color: cor)),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                _subtitulo(s, dias, naoRenovaSozinho),
                style: TextStyle(
                  fontSize: 12,
                  color: s.isDowngradeAgendado || pendente
                      ? const Color(0xFFE65100)
                      : (alerta ? AppColors.primaryRed : AppColors.textSecondary),
                ),
              ),
            ],
          ),
        ),
        if (!isFuncionario) Icon(Icons.chevron_right, size: 20, color: Colors.grey.shade400),
      ],
    );
  }

  String _subtitulo(StatusPagamento s, int? dias, bool naoRenovaSozinho) {
    if (s.temAcesso && s.isDowngradeAgendado) {
      if (s.planoAgendadoChave == 'FREE') {
        return 'Cancelamento agendado · acesso até ${_data(s.proximoVencimento)}';
      }
      return 'Mudança para ${s.planoAgendadoNome ?? s.planoAgendadoChave} em ${_data(s.proximoVencimento)}';
    }
    if (s.origem == 'EMPRESA' && s.empresaStatus == 'SUSPENSA') {
      return s.podeGerenciar 
          ? 'Empresa suspensa — renovar' 
          : 'A assinatura da empresa está suspensa. Fale com o administrador.';
    }
    if (s.temAcesso && s.cancelamentoEfetivo) {
      return s.isApple
          ? 'Cancelada · acesso até ${_data(s.proximoVencimento)}'
          : 'Cancelada · acesso até ${_data(s.proximoVencimento)}';
    }

    if (s.planoChave == 'FREE' && s.temAcesso) {
      return 'Plano Gratuito';
    }

    if (s.isApple) {
      if (!s.temAcesso) {
        return s.status == StatusAssinatura.inadimplente
            ? 'Pendência na Apple · atualizar pagamento'
            : 'Venceu em ${_data(s.proximoVencimento)}';
      }
      return 'Renova em ${_data(s.proximoVencimento)}';
    }

    if (!s.temAcesso) {
      return s.status == StatusAssinatura.pendente
          ? 'Aguardando confirmação do pagamento'
          : 'Venceu em ${_data(s.proximoVencimento)}';
    }
    if (naoRenovaSozinho && dias != null && dias <= 7) {
      final sufixo = AppleIapService.suportado ? '' : ' · toque para renovar';
      return dias <= 0
          ? 'Vence hoje$sufixo'
          : 'Vence em $dias dia${dias == 1 ? '' : 's'}$sufixo';
    }
    if (s.trocaMetodoAgendada) {
      return 'Válida até ${_data(s.proximoVencimento)} · depois via '
          '${s.metodoPagamentoAgendado!.label.toLowerCase()}';
    }
    return naoRenovaSozinho
        ? 'Válida até ${_data(s.proximoVencimento)}'
        : 'Renova em ${_data(s.proximoVencimento)}';
  }

  String _data(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}