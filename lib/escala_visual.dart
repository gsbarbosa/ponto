import 'package:flutter/material.dart';

String formatarHora(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Seletor de hora em formato 24h, usado em várias telas.
Future<TimeOfDay?> escolherHora(
  BuildContext context,
  TimeOfDay inicial,
  String titulo,
) {
  return showTimePicker(
    context: context,
    initialTime: inicial,
    helpText: titulo,
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(alwaysUse24HourFormat: true),
        child: child ?? const SizedBox.shrink(),
      );
    },
  );
}
