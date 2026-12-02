import 'resultado_assinatura.dart';

/// Uma cobrança no histórico do cliente.
///
/// Espelha `GET /pagamentos/historico`. Valores em centavos, como no resto
/// da API.
class ItemHistorico {
  final String id;
  final int valorCentavos;
  final MetodoPagamento? metodoPagamento;
  final bool ehApple;
  final StatusItemPagamento status;
  final int meses;

  /// Só vem preenchido em cobrança PENDENTE — link de boleto pago ou vencido
  /// leva a uma página morta no gateway.
  final String? urlComprovante;

  final DateTime? pagoEm;
  final DateTime? criadoEm;

  const ItemHistorico({
    required this.id,
    required this.valorCentavos,
    required this.status,
    required this.meses,
    this.metodoPagamento,
    this.ehApple = false,
    this.urlComprovante,
    this.pagoEm,
    this.criadoEm,
  });

  factory ItemHistorico.deJson(Map<String, dynamic> j) {
    final metodoBruto = j['metodoPagamento']?.toString();
    return ItemHistorico(
      id: j['id']?.toString() ?? '',
      valorCentavos: int.tryParse(j['valorCentavos']?.toString() ?? '0') ?? 0,
      metodoPagamento: MetodoPagamentoX.deApi(metodoBruto),
      ehApple: metodoBruto?.toUpperCase() == 'APPLE_IAP',
      status: StatusItemPagamentoX.deApi(j['status']?.toString()),
      meses: int.tryParse(j['meses']?.toString() ?? '1') ?? 1,
      urlComprovante: j['urlComprovante']?.toString(),
      pagoEm: DateTime.tryParse(j['pagoEm']?.toString() ?? ''),
      criadoEm: DateTime.tryParse(j['criadoEm']?.toString() ?? ''),
    );
  }

  bool get pendente => status == StatusItemPagamento.pendente;
  bool get pago => status == StatusItemPagamento.pago;
}

enum StatusItemPagamento { pendente, pago, falhou, cancelado, estornado, desconhecido }

extension StatusItemPagamentoX on StatusItemPagamento {
  static StatusItemPagamento deApi(String? v) => switch (v) {
        'PENDENTE' => StatusItemPagamento.pendente,
        'PAGO' => StatusItemPagamento.pago,
        'FALHOU' => StatusItemPagamento.falhou,
        'CANCELADO' => StatusItemPagamento.cancelado,
        'ESTORNADO' => StatusItemPagamento.estornado,
        _ => StatusItemPagamento.desconhecido,
      };

  String get rotulo => switch (this) {
        StatusItemPagamento.pendente => 'Aguardando',
        StatusItemPagamento.pago => 'Pago',
        StatusItemPagamento.falhou => 'Não pago',
        StatusItemPagamento.cancelado => 'Cancelado',
        StatusItemPagamento.estornado => 'Estornado',
        StatusItemPagamento.desconhecido => '—',
      };
}