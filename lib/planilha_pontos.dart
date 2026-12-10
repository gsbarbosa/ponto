import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';

import 'tema.dart';

const _firestoreTimeout = Duration(seconds: 12);

/// Pergunta o mês e gera a planilha mensal de pontos (.xlsx): uma linha por pessoa e dia,
/// com a primeira entrada e a última saída. Disponível para todos os usuários.
Future<void> gerarPlanilhaMensal(BuildContext context) async {
  final comp = await _solicitarCompetenciaPlanilha(context);
  if (comp == null || !context.mounted) return;
  await _gerarPlanilhaCompleta(context, comp);
}

const _mesesPt = <String>[
  'Janeiro',
  'Fevereiro',
  'Março',
  'Abril',
  'Maio',
  'Junho',
  'Julho',
  'Agosto',
  'Setembro',
  'Outubro',
  'Novembro',
  'Dezembro',
];

String _hhmmss(DateTime dt) {
  return '${dt.hour.toString().padLeft(2, '0')}:'
      '${dt.minute.toString().padLeft(2, '0')}:'
      '${dt.second.toString().padLeft(2, '0')}';
}

String _horaExibicao(Map<String, dynamic> d) {
  final horaRaw = (d['hora'] ?? '').toString().trim();
  if (horaRaw.isNotEmpty && horaRaw.toLowerCase() != 'não informado') {
    return horaRaw;
  }
  final tsValue = d['timestamp'];
  final dt = tsValue is Timestamp ? tsValue.toDate() : null;
  if (dt == null) return horaRaw; // pode ser vazio ou "Não informado"
  return _hhmmss(dt);
}

String _competenciaDeDateTime(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  return '$y-$m';
}

DateTime _inicioCompetencia(String competencia) {
  final parts = competencia.split('-');
  final y = int.parse(parts[0]);
  final m = int.parse(parts[1]);
  return DateTime(y, m, 1);
}

DateTime _fimCompetenciaExclusivo(String competencia) {
  final start = _inicioCompetencia(competencia);
  return DateTime(start.year, start.month + 1, 1);
}

Future<String?> _solicitarCompetenciaPlanilha(BuildContext context) async {
  final now = DateTime.now();
  var ano = now.year;
  var mes = now.month;
  final anoMin = now.year - 5;
  final anoMax = now.year + 1;

  return showDialog<String>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (context, setLocal) {
          return AlertDialog(
            title: Text(
              'Competência da planilha',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w700),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Selecione o mês e o ano para exportar todos os pontos desse período.',
                  style: GoogleFonts.dmSans(fontSize: 13, color: Paleta.tintaSuave),
                ),
                const SizedBox(height: 16),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Mês',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      isExpanded: true,
                      value: mes,
                      items: List.generate(
                        12,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text(_mesesPt[i]),
                        ),
                      ),
                      onChanged: (v) {
                        if (v != null) setLocal(() => mes = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Ano',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      isExpanded: true,
                      value: ano,
                      items: [
                        for (var y = anoMin; y <= anoMax; y++)
                          DropdownMenuItem(value: y, child: Text('$y')),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => ano = v);
                      },
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () {
                  final c =
                      '${ano.toString().padLeft(4, '0')}-${mes.toString().padLeft(2, '0')}';
                  Navigator.of(ctx).pop(c);
                },
                child: const Text('Gerar'),
              ),
            ],
          );
        },
      );
    },
  );
}

Future<void> _gerarPlanilhaCompleta(BuildContext context, String competencia) async {
  try {
    final inicioMes = _inicioCompetencia(competencia);
    final fimMesExclusivo = _fimCompetenciaExclusivo(competencia);

    final query = await FirebaseFirestore.instance
        .collection('pontos')
        .where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(inicioMes))
        .where('timestamp', isLessThan: Timestamp.fromDate(fimMesExclusivo))
        .get()
        .timeout(_firestoreTimeout);

    // Agrega por (matricula|data): Data, Nome, Entrada (primeira), Saída (última)
    final map = <String, Map<String, dynamic>>{};
    for (final doc in query.docs) {
      final d = doc.data();
      final nome = (d['nome'] ?? '').toString().trim();
      final matricula = (d['matricula'] ?? '').toString().trim();
      final tipo = (d['tipo'] ?? '').toString().trim();
      final data = (d['data'] ?? '').toString().trim();
      final hora = _horaExibicao(d);
      final tsValue = d['timestamp'];
      final dt = tsValue is Timestamp ? tsValue.toDate() : null;
      if (matricula.isEmpty || data.isEmpty) continue;

      final key = '$matricula|$data';
      map.putIfAbsent(key, () {
        return {
          'data': data,
          'nome': nome,
          'entrada': '',
          'saida': '',
          '_entradaDt': null,
          '_saidaDt': null,
        };
      });
      final row = map[key]!;
      if (nome.isNotEmpty) row['nome'] = nome;

      if (tipo == 'ENTRAR') {
        final current = row['_entradaDt'] as DateTime?;
        if (current == null || (dt != null && dt.isBefore(current))) {
          row['_entradaDt'] = dt ?? current;
          row['entrada'] = hora;
        }
      } else if (tipo == 'SAIR') {
        final current = row['_saidaDt'] as DateTime?;
        if (current == null || (dt != null && dt.isAfter(current))) {
          row['_saidaDt'] = dt ?? current;
          row['saida'] = hora;
        }
      }
    }

    final rows = map.values.toList();
    rows.sort((a, b) {
      final aData = (a['data'] ?? '').toString();
      final bData = (b['data'] ?? '').toString();
      final aNome = (a['nome'] ?? '').toString();
      final bNome = (b['nome'] ?? '').toString();
      final aDt = _parseDataHoraPtBr(aData, '00:00:00') ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bDt = _parseDataHoraPtBr(bData, '00:00:00') ?? DateTime.fromMillisecondsSinceEpoch(0);
      final cmp = aDt.compareTo(bDt);
      return cmp != 0 ? cmp : aNome.compareTo(bNome);
    });

    final excel = xls.Excel.createExcel();
    final sheetName = competencia;
    final sheet = excel[sheetName];

    sheet.appendRow([
      xls.TextCellValue('Data'),
      xls.TextCellValue('Nome'),
      xls.TextCellValue('Entrada'),
      xls.TextCellValue('Saída'),
    ]);

    for (final r in rows) {
      sheet.appendRow([
        xls.TextCellValue((r['data'] ?? '').toString()),
        xls.TextCellValue((r['nome'] ?? '').toString()),
        xls.TextCellValue((r['entrada'] ?? '').toString()),
        xls.TextCellValue((r['saida'] ?? '').toString()),
      ]);
    }

    final bytes = excel.encode();
    if (bytes == null) throw Exception('Falha ao gerar arquivo Excel.');

    final params = ShareParams(
      files: [
        XFile.fromData(
          Uint8List.fromList(bytes),
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          name: 'pontos_$competencia.xlsx',
        ),
      ],
      text: 'Planilha mensal de pontos ($competencia)',
      subject: 'Pontos $competencia',
    );
    await SharePlus.instance.share(params);

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Planilha do mês $competencia gerada com sucesso.')),
    );
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Falha ao gerar planilha: $e'), backgroundColor: Paleta.alerta),
    );
  }
}

DateTime? _parseDataHoraPtBr(String data, String hora) {
  // data: dd/MM/yyyy, hora: HH:mm:ss (ou HH:mm)
  try {
    final parts = data.split('/');
    if (parts.length != 3) return null;
    final hParts = hora.split(':');
    if (hParts.length < 2) return null;
    return DateTime(
      int.parse(parts[2]),
      int.parse(parts[1]),
      int.parse(parts[0]),
      int.parse(hParts[0]),
      int.parse(hParts[1]),
      hParts.length >= 3 ? int.tryParse(hParts[2]) ?? 0 : 0,
    );
  } catch (_) {
    return null;
  }
}
