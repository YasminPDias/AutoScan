import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:flutter/material.dart';

import 'package:autex/models/resultado_assinatura.dart';
import 'package:autex/screens/payment/minha_assinatura_screen.dart';
import 'package:autex/theme/app_colors.dart';

/// Resumo da assinatura no perfil, com atalho para a tela completa.
///
/// Card compacto de propósito: o perfil já é longo (avatar, dados, histórico,
/// configurações), e empilhar o painel inteiro ali enterraria o resto.
///
/// Escuta o AssinaturaStore, então reflete mudanças sem precisar recarregar
/// a tela — quem assina e volta vê o card atualizado.
class CardAssinatura extends StatelessWidget {
  const CardAssinatura({super.key, this.empresaId});

  final String? empresaId;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<StatusPagamento?>(
      valueListenable: AssinaturaStore.instancia.status,
      builder: (context, status, _) {
        return Card(
          margin: EdgeInsets.zero,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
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
              child: status == null
                  ? _buildSemAssinatura()
                  : _buildComAssinatura(status),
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

  Widget _buildComAssinatura(StatusPagamento s) {
    final dias = s.proximoVencimento?.difference(DateTime.now()).inDays;

    // Cartão recorrente se renova sozinho — alertar nesse caso só gera
    // dúvida ("preciso fazer algo?"). O alerta é para quem depende de
    // ação própria: Pix, boleto, ou cartão com cancelamento agendado.
    final naoRenovaSozinho =
        s.metodoPagamento != MetodoPagamento.cartao || s.cancelamentoAgendado;
    final alerta = !s.temAcesso ||
        s.cancelamentoAgendado ||
        (naoRenovaSozinho && dias != null && dias <= 7);

    final (rotulo, cor) = switch (s.status) {
      StatusAssinatura.ativa when s.temAcesso => ('Ativa', const Color(0xFF2E7D32)),
      StatusAssinatura.pendente => ('Aguardando', const Color(0xFFF9A825)),
      StatusAssinatura.inadimplente => ('Pendência', AppColors.primaryRed),
      _ => ('Inativa', AppColors.textSecondary),
    };

    return Row(
      children: [
        Icon(
          alerta ? Icons.error_outline : Icons.workspace_premium,
          color: alerta ? AppColors.primaryRed : AppColors.primaryRed,
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    s.planoChave ?? 'Assinatura',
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
                  color: alerta ? AppColors.primaryRed : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Icon(Icons.chevron_right, size: 20, color: Colors.grey.shade400),
      ],
    );
  }

  String _subtitulo(StatusPagamento s, int? dias, bool naoRenovaSozinho) {
    if (s.cancelamentoAgendado) {
      return 'Cancelada · acesso até ${_data(s.proximoVencimento)}';
    }
    if (!s.temAcesso) {
      return s.status == StatusAssinatura.pendente
          ? 'Aguardando confirmação do pagamento'
          : 'Venceu em ${_data(s.proximoVencimento)}';
    }
    if (naoRenovaSozinho && dias != null && dias <= 7) {
      return dias <= 0
          ? 'Vence hoje · toque para renovar'
          : 'Vence em $dias dia${dias == 1 ? '' : 's'} · toque para renovar';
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