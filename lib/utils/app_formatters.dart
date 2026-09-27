class AppFormatters {
  const AppFormatters._();

  static String decimal2(dynamic value, {String suffix = ''}) {
    final number = _toDouble(value);
    if (number == null) return '-';
    return '${number.toStringAsFixed(2)}$suffix';
  }

  static String money(dynamic value, {String symbol = '\u20B9'}) {
    final number = _toDouble(value);
    if (number == null) return '${symbol}0';
    final amount = number == number.roundToDouble()
        ? number.toInt().toString()
        : number.toStringAsFixed(2);
    return '$symbol$amount';
  }

  static String dateTime(dynamic value) {
    final raw = value?.toString();
    if (raw == null || raw.isEmpty) return '-';
    final date = DateTime.tryParse(raw)?.toLocal();
    if (date == null) return raw;

    final hour = date.hour > 12
        ? date.hour - 12
        : (date.hour == 0 ? 12 : date.hour);
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour >= 12 ? 'PM' : 'AM';
    return '${date.day}/${date.month}/${date.year}, $hour:$minute $period';
  }

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }
}
