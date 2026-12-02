class PlanoPreco {
  final String planoId;
  final String planoChave;
  final String planoNome;
  final String intervalo;
  final int meses;
  final int valorCentavos;
  final List<String> metodosDisponiveis;
  final String? appleProductId;

  const PlanoPreco({
    required this.planoId,
    required this.planoChave,
    required this.planoNome,
    required this.intervalo,
    required this.meses,
    required this.valorCentavos,
    required this.metodosDisponiveis,
    this.appleProductId,
  });

  factory PlanoPreco.fromJson(Map<String, dynamic> j) {
    final metodos = (j['metodosDisponiveis'] as List<dynamic>?)
            ?.map((e) => e.toString().toUpperCase())
            .toList() ??
        [];
    return PlanoPreco(
      planoId: j['planoId']?.toString() ?? '',
      planoChave: j['planoChave']?.toString() ?? '',
      planoNome: j['planoNome']?.toString() ?? '',
      intervalo: j['intervalo']?.toString() ?? 'MENSAL',
      meses: int.tryParse(j['meses']?.toString() ?? '1') ?? 1,
      valorCentavos: int.tryParse(j['valorCentavos']?.toString() ?? '0') ?? 0,
      metodosDisponiveis: metodos,
      appleProductId: j['appleProductId']?.toString(),
    );
  }

  /// Valor em reais convertido de centavos: `valorCentavos / 100` (Seção 14.2)
  double get valor => valorCentavos / 100.0;

  bool get aceitaPix => metodosDisponiveis.contains('PIX');
  bool get aceitaCartao => metodosDisponiveis.contains('CARTAO');
  bool get aceitaBoleto => metodosDisponiveis.contains('BOLETO');

  String get valorFormatado =>
      'R\$ ${valor.toStringAsFixed(2).replaceAll('.', ',')}';
}
