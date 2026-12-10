import 'package:excel/excel.dart' as xls;
import 'package:flutter_test/flutter_test.dart';
import 'package:ponto_app/escala.dart';
import 'package:ponto_app/escala_planilha.dart';

void main() {
  test('planilha da escala: horário, folga e férias', () {
    final mes = DateTime(2026, 12);
    const ana = PessoaEscala('Ana', '1');
    const luiz = PessoaEscala('Luiz', '2');
    final itens = [
      ItemEscala(data: '2026-12-07', matricula: '1', nome: 'Ana', chegada: '09:00', saida: '18:30'),
      ItemEscala(data: '2026-12-08', matricula: '2', nome: 'Luiz', chegada: '', saida: '', tipo: 'ferias'),
    ];
    final bytes = gerarPlanilhaEscala(mes, itens, [ana, luiz]);
    final excel = xls.Excel.decodeBytes(bytes);
    final textos = <String>[];
    for (final t in excel.tables.values) {
      for (final row in t.rows) {
        for (final c in row) {
          final v = c?.value;
          if (v != null) textos.add(v.toString());
        }
      }
    }
    expect(textos, contains('09h - 18h30')); // Ana, segunda 07/12
    expect(textos, contains('Férias')); // Luiz, terça 08/12
    expect(textos.where((t) => t == 'Folga').length, greaterThan(10)); // demais dias
    expect(textos, contains('Ana'));
    expect(textos, contains('Luiz'));
  });
}
