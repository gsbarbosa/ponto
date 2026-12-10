import 'dart:typed_data';

import 'package:excel/excel.dart' as xls;
import 'package:share_plus/share_plus.dart';

import 'escala.dart';

const _meses = [
  'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho',
  'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro',
];
const _diasSemana = ['Domingo', 'Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado'];

String _dd(int n) => n.toString().padLeft(2, '0');

/// "09:00" -> "09h", "09:30" -> "09h30"
String _hora(String hhmm) {
  final p = hhmm.split(':');
  if (p.length < 2) return hhmm;
  return p[1] == '00' ? '${p[0]}h' : '${p[0]}h${p[1]}';
}

/// Gera a planilha da escala do mês (um bloco por semana, domingo a sábado, uma linha por pessoa)
/// e abre o compartilhamento. Quem não está na escala do dia aparece como "Folga".
Future<void> compartilharEscalaMes(
  DateTime mes,
  List<ItemEscala> itens,
  List<PessoaEscala> pessoas,
) async {
  final bytes = gerarPlanilhaEscala(mes, itens, pessoas);
  final tituloMes = '${_meses[mes.month - 1]} ${mes.year}';
  await SharePlus.instance.share(ShareParams(
    files: [
      XFile.fromData(
        Uint8List.fromList(bytes),
        mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        name: 'escala_${mes.year}-${_dd(mes.month)}.xlsx',
      ),
    ],
    text: 'Escala de $tituloMes',
    subject: 'Escala $tituloMes',
  ));
}

/// Monta o .xlsx da escala do mês (bytes).
List<int> gerarPlanilhaEscala(
  DateTime mes,
  List<ItemEscala> itens,
  List<PessoaEscala> pessoas,
) {
  // Pessoas da planilha: lista conhecida + qualquer um que apareça na escala do mês.
  final porMatricula = <String, PessoaEscala>{for (final p in pessoas) p.matricula: p};
  for (final i in itens) {
    porMatricula.putIfAbsent(i.matricula, () => PessoaEscala(i.nome, i.matricula));
  }
  final lista = porMatricula.values.toList()
    ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));

  final porDia = <String, ItemEscala>{for (final i in itens) '${i.matricula}|${i.data}': i};

  final tituloMes = '${_meses[mes.month - 1]} ${mes.year}';
  final nomeAba = 'Escala ${_dd(mes.month)}-${mes.year}';
  final excel = xls.Excel.createExcel();
  final sheet = excel[nomeAba];
  excel.setDefaultSheet(nomeAba);
  excel.delete('Sheet1');

  xls.CellStyle estilo({String? fundo, bool negrito = false, String? cor, int? tamanho}) => xls.CellStyle(
        backgroundColorHex: fundo == null ? xls.ExcelColor.none : xls.ExcelColor.fromHexString(fundo),
        fontColorHex: cor == null ? xls.ExcelColor.black : xls.ExcelColor.fromHexString(cor),
        bold: negrito,
        fontSize: tamanho,
        horizontalAlign: xls.HorizontalAlign.Center,
        verticalAlign: xls.VerticalAlign.Center,
        textWrapping: xls.TextWrapping.WrapText,
      );

  final sTitulo = estilo(negrito: true, tamanho: 16);
  final sLegenda = estilo(tamanho: 10, cor: '#737373');
  final sCabecalho = estilo(fundo: '#262626', cor: '#FFFFFF', negrito: true);
  final sNome = estilo(negrito: true, fundo: '#F5F5F5');
  final sTrabalho = estilo(fundo: '#D9EAD3', negrito: true);
  final sFolga = estilo(fundo: '#EFEFEF', cor: '#8E8E8E');
  final sFerias = estilo(fundo: '#FFF2CC', negrito: true);
  final sFora = estilo();

  void escreve(int col, int lin, String texto, xls.CellStyle st) {
    final c = sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: lin));
    c.value = xls.TextCellValue(texto);
    c.cellStyle = st;
  }

  var lin = 0;
  escreve(0, lin++, 'Escala · $tituloMes', sTitulo);
  escreve(0, lin++, 'Verde = trabalha (chegada - saída) · Cinza = folga · Amarelo = férias', sLegenda);
  lin++;

  // Semanas (domingo a sábado) que cobrem o mês.
  final primeiro = DateTime(mes.year, mes.month, 1);
  final ultimo = DateTime(mes.year, mes.month + 1, 0);
  var inicioSemana = primeiro.subtract(Duration(days: primeiro.weekday % 7));
  while (!inicioSemana.isAfter(ultimo)) {
    escreve(0, lin, 'Nome', sCabecalho);
    final dias = [for (var k = 0; k < 7; k++) DateTime(inicioSemana.year, inicioSemana.month, inicioSemana.day + k)];
    for (var k = 0; k < 7; k++) {
      final d = dias[k];
      escreve(k + 1, lin, '${_diasSemana[k]}\n${_dd(d.day)}/${_dd(d.month)}', sCabecalho);
    }
    lin++;
    for (final p in lista) {
      escreve(0, lin, p.nome, sNome);
      for (var k = 0; k < 7; k++) {
        final d = dias[k];
        if (d.month != mes.month) {
          escreve(k + 1, lin, '', sFora);
          continue;
        }
        final chave = '${d.year}-${_dd(d.month)}-${_dd(d.day)}';
        final item = porDia['${p.matricula}|$chave'];
        if (item == null) {
          escreve(k + 1, lin, 'Folga', sFolga);
        } else if (item.ferias) {
          escreve(k + 1, lin, 'Férias', sFerias);
        } else {
          escreve(k + 1, lin, '${_hora(item.chegada)} - ${_hora(item.saida)}', sTrabalho);
        }
      }
      lin++;
    }
    lin++; // linha em branco entre semanas
    inicioSemana = DateTime(inicioSemana.year, inicioSemana.month, inicioSemana.day + 7);
  }

  sheet.setColumnWidth(0, 18);
  for (var k = 1; k <= 7; k++) {
    sheet.setColumnWidth(k, 15);
  }

  final bytes = excel.encode();
  if (bytes == null) throw Exception('Falha ao gerar arquivo Excel.');
  return bytes;
}
