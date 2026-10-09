import 'package:flutter/services.dart';

/// Validação de CNPJ compatível com o formato numérico e com o
/// alfanumérico (IN RFB 2.229/2024, emitido desde jul/2026).
///
/// Formato: 12 caracteres [0-9A-Z] + 2 dígitos verificadores numéricos.
/// O cálculo do DV é o mesmo módulo 11 de sempre, mas cada caractere vale
/// (código ASCII - 48): '0'..'9' = 0..9, 'A' = 17, 'B' = 18 ... 'Z' = 42.
/// Para CNPJs só numéricos o resultado é idêntico ao algoritmo antigo.
class CnpjValidator {
  CnpjValidator._();

  static final _formato = RegExp(r'^[0-9A-Z]{12}[0-9]{2}$');
  static final _repetido = RegExp(r'^(.)\1{13}$');

  /// Remove máscara e espaços, mantendo letras (em maiúsculas) e dígitos.
  /// Use SEMPRE isto em vez de `replaceAll(RegExp(r'[^0-9]'), '')`,
  /// que destrói CNPJs alfanuméricos.
  static String limpar(String valor) =>
      valor.toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');

  static bool isValid(String valor) {
    final c = limpar(valor);
    if (!_formato.hasMatch(c)) return false;
    if (_repetido.hasMatch(c)) return false;

    final base = c.substring(0, 12);
    final d1 = _dv(base);
    final d2 = _dv('$base$d1');
    return c.endsWith('$d1$d2');
  }

  static int _dv(String base) {
    final pesos = base.length == 12
        ? const [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]
        : const [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];
    var soma = 0;
    for (var i = 0; i < base.length; i++) {
      soma += (base.codeUnitAt(i) - 48) * pesos[i];
    }
    final resto = soma % 11;
    return resto < 2 ? 0 : 11 - resto;
  }

  /// Formata para exibição: XX.XXX.XXX/XXXX-XX
  static String formatar(String valor) {
    final c = limpar(valor);
    if (c.length != 14) return valor;
    return '${c.substring(0, 2)}.${c.substring(2, 5)}.${c.substring(5, 8)}/'
        '${c.substring(8, 12)}-${c.substring(12)}';
  }
}

/// Máscara de CNPJ que aceita letras nas 12 primeiras posições e só
/// dígitos nas 2 últimas (DV). A máscara visual é a mesma do formato antigo.
class CnpjInputFormatter extends TextInputFormatter {
  static final _alfanum = RegExp(r'[0-9A-Z]');
  static final _digito = RegExp(r'[0-9]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final buffer = StringBuffer();
    var count = 0;

    for (final ch in newValue.text.toUpperCase().split('')) {
      if (count >= 14) break;
      if (!_alfanum.hasMatch(ch)) continue;
      if (count >= 12 && !_digito.hasMatch(ch)) continue;

      if (count == 2 || count == 5) buffer.write('.');
      if (count == 8) buffer.write('/');
      if (count == 12) buffer.write('-');
      buffer.write(ch);
      count++;
    }

    final texto = buffer.toString();
    return TextEditingValue(
      text: texto,
      selection: TextSelection.collapsed(offset: texto.length),
    );
  }
}

const kUfs = [
  'AC', 'AL', 'AP', 'AM', 'BA', 'CE', 'DF', 'ES', 'GO', 'MA', 'MT', 'MS', 'MG',
  'PA', 'PB', 'PR', 'PE', 'PI', 'RJ', 'RN', 'RS', 'RO', 'RR', 'SC', 'SP', 'SE',
  'TO',
];

final kEmailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');