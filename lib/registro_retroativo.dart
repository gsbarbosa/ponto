import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'demo.dart';
import 'escala_visual.dart' show escolherHora, formatarHora;
import 'tema.dart';

const _timeout = Duration(seconds: 12);

/// Abre o diálogo "Marcar ponto". Retorna a lista do que foi salvo
/// (`['entrada']`, `['saída']` ou ambos) ou null se o usuário cancelou.
Future<List<String>?> mostrarRegistroRetroativo(
  BuildContext context, {
  required String nome,
  required String matricula,
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (_) => _RegistroRetroativoDialog(nome: nome, matricula: matricula),
  );
}

class _RegistroRetroativoDialog extends StatefulWidget {
  const _RegistroRetroativoDialog({required this.nome, required this.matricula});

  final String nome;
  final String matricula;

  @override
  State<_RegistroRetroativoDialog> createState() => _RegistroRetroativoDialogState();
}

class _RegistroRetroativoDialogState extends State<_RegistroRetroativoDialog> {
  DateTime? _dia;
  TimeOfDay? _entrada;
  TimeOfDay? _saida;
  bool _salvando = false;

  String _dataStr(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  void _aviso(String texto) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(texto), backgroundColor: Paleta.aviso),
    );
  }

  Future<void> _escolherDia() async {
    final hoje = DateTime.now();
    final escolhido = await showDatePicker(
      context: context,
      initialDate: _dia ?? hoje.subtract(const Duration(days: 1)),
      firstDate: hoje.subtract(const Duration(days: 90)),
      lastDate: hoje,
      helpText: 'Qual dia você esqueceu?',
    );
    if (escolhido != null && mounted) setState(() => _dia = escolhido);
  }

  Future<void> _escolherEntrada() async {
    final h = await escolherHora(
      context,
      _entrada ?? const TimeOfDay(hour: 9, minute: 0),
      'Horário de entrada',
    );
    if (h != null && mounted) setState(() => _entrada = h);
  }

  Future<void> _escolherSaida() async {
    final h = await escolherHora(
      context,
      _saida ?? const TimeOfDay(hour: 18, minute: 0),
      'Horário de saída',
    );
    if (h != null && mounted) setState(() => _saida = h);
  }

  Future<void> _salvar() async {
    final dia = _dia;
    if (dia == null) return _aviso('Escolha o dia que você esqueceu.');
    if (_entrada == null && _saida == null) {
      return _aviso('Informe o horário de entrada e/ou de saída.');
    }
    DateTime? montar(TimeOfDay? t) =>
        t == null ? null : DateTime(dia.year, dia.month, dia.day, t.hour, t.minute);
    final entrada = montar(_entrada);
    final saida = montar(_saida);

    final agora = DateTime.now();
    if ((entrada != null && entrada.isAfter(agora)) ||
        (saida != null && saida.isAfter(agora))) {
      return _aviso('Não é possível registrar um horário que ainda não aconteceu.');
    }
    if (entrada != null && saida != null && !saida.isAfter(entrada)) {
      return _aviso('A saída precisa ser depois da entrada.');
    }

    setState(() => _salvando = true);
    try {
      final salvos = <String>[];
      if (entrada != null && await _gravar('ENTRAR', entrada)) salvos.add('entrada');
      if (saida != null && await _gravar('SAIR', saida)) salvos.add('saída');
      if (!mounted) return;
      Navigator.of(context).pop(salvos);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Falha ao salvar: $e'), backgroundColor: Paleta.alerta),
      );
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  /// Grava (ou, com confirmação, substitui) a marcação. Retorna false se o usuário
  /// preferiu manter a que já existia.
  Future<bool> _gravar(String tipo, DateTime quando) async {
    final data = _dataStr(quando);
    final hora =
        '${quando.hour.toString().padLeft(2, '0')}:${quando.minute.toString().padLeft(2, '0')}:00';

    if (kDemo) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return true; // modo de teste: nada é gravado
    }

    final col = FirebaseFirestore.instance.collection('pontos');
    final existentes = await col
        .where('matricula', isEqualTo: widget.matricula)
        .where('data', isEqualTo: data)
        .where('tipo', isEqualTo: tipo)
        .get()
        .timeout(_timeout);

    if (existentes.docs.isNotEmpty) {
      final atual = (existentes.docs.first.data()['hora'] ?? '').toString();
      if (!mounted) return false;
      final nomeTipo = tipo == 'ENTRAR' ? 'entrada' : 'saída';
      final substituir = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Já existe uma $nomeTipo'),
          content: Text(
            'Em $data já há $nomeTipo registrada às $atual.\n'
            'Substituir por $hora?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Manter a atual'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Substituir'),
            ),
          ],
        ),
      );
      if (substituir != true) return false;
      await col.doc(existentes.docs.first.id).update({
        'hora': hora,
        'timestamp': Timestamp.fromDate(quando),
        'updatedAt': FieldValue.serverTimestamp(),
        'origem': 'registro_retroativo',
        'provisorio': false,
      }).timeout(_timeout);
      return true;
    }

    await col.add({
      'nome': widget.nome,
      'matricula': widget.matricula,
      'tipo': tipo,
      'data': data,
      'hora': hora,
      'timestamp': Timestamp.fromDate(quando),
      'createdAt': FieldValue.serverTimestamp(),
      'origem': 'registro_retroativo',
    }).timeout(_timeout);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Marcar ponto'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Informe o dia e os horários em que você trabalhou. '
              'O registro entra na planilha mensal normalmente.',
              style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.tintaSuave),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _salvando ? null : _escolherDia,
              icon: const Icon(Icons.calendar_month),
              label: Text(_dia == null ? 'Escolher o dia' : _dataStr(_dia!)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _salvando ? null : _escolherEntrada,
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.login, size: 18),
                    label: Text(_entrada == null ? 'Entrada' : formatarHora(_entrada!)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _salvando ? null : _escolherSaida,
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.logout, size: 18),
                    label: Text(_saida == null ? 'Saída' : formatarHora(_saida!)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Pode informar só a entrada ou só a saída, se esse for o caso.',
              style: GoogleFonts.dmSans(fontSize: 11, color: Paleta.tintaSuave),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _salvando ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _salvando ? null : _salvar,
          child: _salvando
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Salvar'),
        ),
      ],
    );
  }
}
