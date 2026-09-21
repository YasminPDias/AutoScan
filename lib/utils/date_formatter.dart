/// Utilitários para conversão e formatação de datas recebidas da API para o fuso horário local.
class DateFormatter {
  /// Converte strings de data ou DateTime da API (em UTC) para o DateTime no fuso horário local.
  static DateTime parseApiDate(dynamic raw) {
    if (raw == null) return DateTime.now();
    if (raw is DateTime) {
      return raw.isUtc ? raw.toLocal() : raw;
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return DateTime.now();

    try {
      // Se a string ISO não contém especificação de fuso horário ('Z' ou offset +/-XX:XX),
      // adiciona 'Z' porque as datas vindas da API/backend são em UTC.
      String iso = str;
      if (!iso.endsWith('Z') && !RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(iso)) {
        iso = '${iso}Z';
      }
      final parsed = DateTime.tryParse(iso) ?? DateTime.tryParse(str);
      return parsed != null ? parsed.toLocal() : DateTime.now();
    } catch (_) {
      return DateTime.now();
    }
  }

  /// Retorna apenas a hora formatada em HH:mm no fuso horário local.
  static String formatHora(dynamic raw) {
    final dt = parseApiDate(raw);
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// Retorna data e hora formatadas (ex: "Hoje 14:02", "Ontem 14:02" ou "21/09/2026 14:02")
  static String formatDataHora(dynamic raw) {
    if (raw == null || raw.toString().trim().isEmpty) return '';
    final dt = parseApiDate(raw);
    final hoje = DateTime.now();
    final ontem = hoje.subtract(const Duration(days: 1));
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');

    if (dt.year == hoje.year && dt.month == hoje.month && dt.day == hoje.day) {
      return 'Hoje $h:$m';
    }
    if (dt.year == ontem.year && dt.month == ontem.month && dt.day == ontem.day) {
      return 'Ontem $h:$m';
    }
    final d = dt.day.toString().padLeft(2, '0');
    final mes = dt.month.toString().padLeft(2, '0');
    return '$d/$mes/${dt.year} $h:$m';
  }

  /// Retorna apenas a data formatada em DD/MM/YYYY.
  static String formatData(dynamic raw) {
    if (raw == null || raw.toString().trim().isEmpty) return '';
    final dt = parseApiDate(raw);
    final d = dt.day.toString().padLeft(2, '0');
    final mes = dt.month.toString().padLeft(2, '0');
    return '$d/$mes/${dt.year}';
  }
}
