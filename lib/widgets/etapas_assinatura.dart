import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Indicador "Etapa X de 2" usado no fluxo do plano empresarial
/// (1 = dados da empresa, 2 = pagamento).
class EtapasAssinatura extends StatelessWidget {
  final int atual;
  const EtapasAssinatura({super.key, required this.atual});

  static const _etapas = ['Empresa', 'Pagamento'];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        children: [
          for (var i = 0; i < _etapas.length; i++) ...[
            if (i > 0)
              Expanded(
                child: Container(
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  color: i < atual ? AppColors.primaryRed : AppColors.divider,
                ),
              ),
            _passo(i + 1, _etapas[i]),
          ],
        ],
      ),
    );
  }

  Widget _passo(int n, String label) {
    final feito = n < atual;
    final ativo = n == atual;
    final cor = (feito || ativo) ? AppColors.primaryRed : AppColors.textSecondary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 13,
          backgroundColor: (feito || ativo) ? AppColors.primaryRed : AppColors.divider,
          child: feito
              ? const Icon(Icons.check, size: 15, color: Colors.white)
              : Text('$n',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ativo ? Colors.white : AppColors.textSecondary,
                  )),
        ),
        const SizedBox(width: 8),
        Text(label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: ativo ? FontWeight.w600 : FontWeight.normal,
              color: cor,
            )),
      ],
    );
  }
}
