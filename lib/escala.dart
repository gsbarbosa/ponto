import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'demo.dart';
import 'escala_planilha.dart';
import 'escala_visual.dart' show escolherHora, formatarHora;
import 'tema.dart';

// Escala de trabalho + pontos automáticos provisórios.
//
// Coleção `escalas/{id}`: data (yyyy-MM-dd), matricula, nome, chegada (HH:mm), saida (HH:mm),
//   entradaResolvida / saidaResolvida (o app já tratou aquele horário), createdAt.
// Ponto automático em `pontos/auto_<escalaId>_<TIPO>`: origem 'escala_automatica',
//   provisorio true até a pessoa confirmar, editar ou cancelar.
//
// Limite atual: os pontos automáticos são gerados quando o app é aberto (ou volta ao primeiro
// plano) depois do horário da escala. Gerar com o app fechado e avisar por notificação exige
// Cloud Functions + FCM (plano Blaze do Firebase).

const _timeout = Duration(seconds: 12);
// Usa a coleção 'fechamentos' (já liberada nas regras atuais e sem uso) para não exigir mudança no backend.
const _colEscalas = 'fechamentos';
const _diasRetroativos = 7;

String _dd(int n) => n.toString().padLeft(2, '0');
String chaveDia(DateTime d) => '${d.year}-${_dd(d.month)}-${_dd(d.day)}';
String dataBr(DateTime d) => '${_dd(d.day)}/${_dd(d.month)}/${d.year}';
String _dataCurta(DateTime d) => '${_dd(d.day)}/${_dd(d.month)}';

DateTime? _diaDeChave(String c) {
  final p = c.split('-');
  if (p.length != 3) return null;
  final a = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
  if (a == null || m == null || d == null) return null;
  return DateTime(a, m, d);
}

TimeOfDay? _horaDe(String s) {
  final p = s.split(':');
  if (p.length < 2) return null;
  final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
  if (h == null || m == null) return null;
  return TimeOfDay(hour: h, minute: m);
}

String _hhmmss(DateTime d) => '${_dd(d.hour)}:${_dd(d.minute)}:00';

class ItemEscala {
  ItemEscala({
    this.id,
    required this.data,
    required this.matricula,
    required this.nome,
    required this.chegada,
    required this.saida,
    this.tipo = 'trabalho',
  });

  final String? id;
  final String data; // yyyy-MM-dd
  final String matricula;
  final String nome;
  final String chegada; // HH:mm
  final String saida; // HH:mm
  final String tipo; // 'trabalho' | 'ferias'

  bool get ferias => tipo == 'ferias';

  factory ItemEscala.doc(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data();
    return ItemEscala(
      id: d.id,
      data: (m['data'] ?? '').toString(),
      matricula: (m['matricula'] ?? '').toString(),
      nome: (m['nome'] ?? '').toString(),
      chegada: (m['chegada'] ?? '').toString(),
      saida: (m['saida'] ?? '').toString(),
      tipo: (m['tipo'] ?? 'trabalho').toString(),
    );
  }
}

/// Dias de férias seguidos (sem buracos) que contêm o dia [chave] (yyyy-MM-dd).
List<ItemEscala> blocoDeFerias(List<ItemEscala> ferias, String chave) {
  final ordenadas = [...ferias]..sort((a, b) => a.data.compareTo(b.data));
  final i = ordenadas.indexWhere((x) => x.data == chave);
  if (i < 0) return const [];
  bool seguidos(ItemEscala a, ItemEscala b) {
    final da = _diaDeChave(a.data), db = _diaDeChave(b.data);
    if (da == null || db == null) return false;
    return DateTime(da.year, da.month, da.day + 1) == db;
  }

  var ini = i, fim = i;
  while (ini > 0 && seguidos(ordenadas[ini - 1], ordenadas[ini])) {
    ini--;
  }
  while (fim < ordenadas.length - 1 && seguidos(ordenadas[fim], ordenadas[fim + 1])) {
    fim++;
  }
  return ordenadas.sublist(ini, fim + 1);
}

class PessoaEscala {
  const PessoaEscala(this.nome, this.matricula);
  final String nome;
  final String matricula;
}

/// Acesso aos dados da escala. Em modo de teste (kDemo) tudo fica só na memória.
class Escalas {
  Escalas._();

  static final List<ItemEscala> _demo = [];
  static final _demoCtrl = StreamController<void>.broadcast();
  static int _demoSeq = 0;

  static Stream<List<ItemEscala>> mes(DateTime mes) async* {
    final ini = chaveDia(DateTime(mes.year, mes.month, 1));
    final fim = chaveDia(DateTime(mes.year, mes.month + 1, 1));
    if (kDemo) {
      List<ItemEscala> filtra() =>
          _demo.where((e) => e.data.compareTo(ini) >= 0 && e.data.compareTo(fim) < 0).toList();
      yield filtra();
      await for (final _ in _demoCtrl.stream) {
        yield filtra();
      }
    } else {
      yield* FirebaseFirestore.instance
          .collection(_colEscalas)
          .where('data', isGreaterThanOrEqualTo: ini)
          .where('data', isLessThan: fim)
          .snapshots()
          .map((s) => s.docs.map(ItemEscala.doc).toList());
    }
  }

  static Future<void> salvar(ItemEscala e) async {
    if (kDemo) {
      _demo.removeWhere((x) => x.id != null && x.id == e.id);
      _demo.add(ItemEscala(
        id: e.id ?? 'demo${_demoSeq++}',
        data: e.data,
        matricula: e.matricula,
        nome: e.nome,
        chegada: e.chegada,
        saida: e.saida,
        tipo: e.tipo,
      ));
      _demoCtrl.add(null);
      return;
    }
    final col = FirebaseFirestore.instance.collection(_colEscalas);
    final campos = {
      'data': e.data,
      'matricula': e.matricula,
      'nome': e.nome,
      'chegada': e.chegada,
      'saida': e.saida,
      'tipo': e.tipo,
    };
    if (e.id == null) {
      await col.add({
        ...campos,
        'entradaResolvida': false,
        'saidaResolvida': false,
        'createdAt': FieldValue.serverTimestamp(),
      }).timeout(_timeout);
    } else {
      await col.doc(e.id).update({...campos, 'updatedAt': FieldValue.serverTimestamp()}).timeout(_timeout);
    }
  }

  /// Marca férias de [ini] a [fim] (inclusive). Substitui o que já houvesse nesses dias.
  static Future<int> declararFerias(PessoaEscala p, DateTime ini, DateTime fim) async {
    final dias = <DateTime>[];
    for (var d = DateTime(ini.year, ini.month, ini.day);
        !d.isAfter(fim);
        d = DateTime(d.year, d.month, d.day + 1)) {
      dias.add(d);
    }
    final chaves = dias.map(chaveDia).toSet();
    if (kDemo) {
      _demo.removeWhere((x) => x.matricula == p.matricula && chaves.contains(x.data));
      for (final d in dias) {
        _demo.add(ItemEscala(
          id: 'demo${_demoSeq++}',
          data: chaveDia(d),
          matricula: p.matricula,
          nome: p.nome,
          chegada: '',
          saida: '',
          tipo: 'ferias',
        ));
      }
      _demoCtrl.add(null);
      return dias.length;
    }
    final db = FirebaseFirestore.instance;
    final col = db.collection(_colEscalas);
    final antigos = await col.where('matricula', isEqualTo: p.matricula).get().timeout(_timeout);
    final batch = db.batch();
    for (final d in antigos.docs) {
      if (chaves.contains((d.data()['data'] ?? '').toString())) batch.delete(d.reference);
    }
    for (final d in dias) {
      batch.set(col.doc(), {
        'data': chaveDia(d),
        'matricula': p.matricula,
        'nome': p.nome,
        'chegada': '',
        'saida': '',
        'tipo': 'ferias',
        'entradaResolvida': true, // férias não geram ponto automático
        'saidaResolvida': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit().timeout(_timeout);
    return dias.length;
  }

  /// Todos os dias de férias já marcados para a pessoa (de qualquer mês).
  static Future<List<ItemEscala>> feriasDe(String matricula) async {
    List<ItemEscala> ordena(List<ItemEscala> l) => l..sort((a, b) => a.data.compareTo(b.data));
    if (kDemo) {
      return ordena(_demo.where((x) => x.matricula == matricula && x.ferias).toList());
    }
    final snap = await FirebaseFirestore.instance
        .collection(_colEscalas)
        .where('matricula', isEqualTo: matricula)
        .get()
        .timeout(_timeout);
    return ordena([
      for (final d in snap.docs)
        if (d.data()['tipo'] == 'ferias') ItemEscala.doc(d),
    ]);
  }

  static Future<void> removerVarios(List<ItemEscala> itens) async {
    if (kDemo) {
      final ids = itens.map((e) => e.id).toSet();
      _demo.removeWhere((x) => ids.contains(x.id));
      _demoCtrl.add(null);
      return;
    }
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    for (final i in itens) {
      if (i.id != null) batch.delete(db.collection(_colEscalas).doc(i.id));
    }
    await batch.commit().timeout(_timeout);
  }

  static Future<void> excluir(ItemEscala e) async {
    if (kDemo) {
      _demo.removeWhere((x) => x.id == e.id);
      _demoCtrl.add(null);
      return;
    }
    await FirebaseFirestore.instance.collection(_colEscalas).doc(e.id).delete().timeout(_timeout);
  }

  /// A equipe da escala. Só os nomes ficam no código; a matrícula de cada um é descoberta
  /// nos pontos já registrados (pelo primeiro nome). Quem ainda não bateu ponto nenhum fica com
  /// matrícula provisória ("pendente-…") até alguém bater o primeiro ponto.
  static Future<List<PessoaEscala>> pessoas() async {
    if (kDemo) {
      const exemplo = [
        PessoaEscala('Aminas', '101'),
        PessoaEscala('Ana', '102'),
        PessoaEscala('Andrey', '103'),
        PessoaEscala('Ângelo', '104'),
        PessoaEscala('Fernando', '105'),
        PessoaEscala('Isaías', '106'),
        PessoaEscala('Luiz', '107'),
      ];
      return exemplo;
    }
    try {
      final s = await FirebaseFirestore.instance
          .collection('pontos')
          .orderBy('timestamp', descending: true)
          .limit(800)
          .get()
          .timeout(_timeout);
      final porPrimeiroNome = <String, String>{}; // primeiro nome normalizado -> matrícula mais recente
      for (final d in s.docs) {
        final m = d.data();
        final mat = (m['matricula'] ?? '').toString();
        final nome = _semAcento((m['nome'] ?? '').toString()).trim();
        if (mat.isEmpty || nome.isEmpty) continue;
        porPrimeiroNome.putIfAbsent(nome.split(RegExp(r'\s+')).first, () => mat);
      }
      final lista = <PessoaEscala>[];
      for (final e in _equipe) {
        String? mat;
        for (final entry in porPrimeiroNome.entries) {
          if (e.casa(entry.key)) {
            mat = entry.value;
            break;
          }
        }
        lista.add(PessoaEscala(e.nome, mat ?? 'pendente-${_semAcento(e.nome)}'));
      }
      lista.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      return lista;
    } catch (_) {
      return const [];
    }
  }
}

String _semAcento(String t) {
  const de = 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ';
  const para = 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC';
  final b = StringBuffer();
  for (final r in t.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    final i = de.indexOf(c);
    b.write(i >= 0 ? para[i].toLowerCase() : c);
  }
  return b.toString();
}

final _equipe = <({String nome, bool Function(String) casa})>[
  (nome: 'Aminas', casa: (p) => p.startsWith('amina')),
  (nome: 'Ana', casa: (p) => p == 'ana'),
  (nome: 'Andrey', casa: (p) => p == 'andrey' || p == 'andrei'),
  (nome: 'Ângelo', casa: (p) => p == 'angelo'),
  (nome: 'Fernando', casa: (p) => p == 'fernando'),
  (nome: 'Isaías', casa: (p) => p == 'isaias'),
  (nome: 'Luiz', casa: (p) => p == 'luiz'),
];

/// Gera os pontos automáticos provisórios das escalas da pessoa cujo horário já passou
/// e em que ela não bateu o ponto por conta própria. Retorna quantos pontos criou.
Future<int> aplicarEscalasPendentes({required String nome, required String matricula}) async {
  if (kDemo) return 0;
  final db = FirebaseFirestore.instance;
  final agora = DateTime.now();
  final limite = chaveDia(agora.subtract(const Duration(days: _diasRetroativos)));
  final hoje = chaveDia(agora);

  final snap = await db
      .collection(_colEscalas)
      .where('matricula', isEqualTo: matricula)
      .get()
      .timeout(_timeout);
  final pendentes = snap.docs.where((d) {
    final m = d.data();
    final dia = (m['data'] ?? '').toString();
    final tudo = m['entradaResolvida'] == true && m['saidaResolvida'] == true;
    if (m['tipo'] == 'ferias') return false;
    return !tudo && dia.compareTo(limite) >= 0 && dia.compareTo(hoje) <= 0;
  }).toList();
  if (pendentes.isEmpty) return 0;

  final pontos = await db
      .collection('pontos')
      .where('matricula', isEqualTo: matricula)
      .get()
      .timeout(_timeout);
  final existentes = <String>{
    for (final d in pontos.docs) '${d.data()['data']}|${d.data()['tipo']}',
  };

  var criados = 0;
  Future<void> criar(String escalaId, String tipo, DateTime quando) async {
    await db.collection('pontos').doc('auto_${escalaId}_$tipo').set({
      'nome': nome,
      'matricula': matricula,
      'tipo': tipo,
      'data': dataBr(quando),
      'hora': _hhmmss(quando),
      'timestamp': Timestamp.fromDate(quando),
      'createdAt': FieldValue.serverTimestamp(),
      'origem': 'escala_automatica',
      'provisorio': true,
      'escalaId': escalaId,
    }).timeout(_timeout);
    existentes.add('${dataBr(quando)}|$tipo');
    criados++;
  }

  for (final d in pendentes) {
    final m = d.data();
    final dia = _diaDeChave((m['data'] ?? '').toString());
    final c = _horaDe((m['chegada'] ?? '').toString());
    final s = _horaDe((m['saida'] ?? '').toString());
    if (dia == null || c == null || s == null) continue;
    final ini = DateTime(dia.year, dia.month, dia.day, c.hour, c.minute);
    var fim = DateTime(dia.year, dia.month, dia.day, s.hour, s.minute);
    if (!fim.isAfter(ini)) fim = fim.add(const Duration(days: 1));

    final marcar = <String, dynamic>{};
    if (m['entradaResolvida'] != true && !agora.isBefore(ini)) {
      // Se a pessoa já bateu a entrada naquele dia, vale o que ela bateu.
      if (!existentes.contains('${dataBr(ini)}|ENTRAR')) await criar(d.id, 'ENTRAR', ini);
      marcar['entradaResolvida'] = true;
    }
    if (m['saidaResolvida'] != true && !agora.isBefore(fim)) {
      if (!existentes.contains('${dataBr(fim)}|SAIR')) await criar(d.id, 'SAIR', fim);
      marcar['saidaResolvida'] = true;
    }
    if (marcar.isNotEmpty) await d.reference.update(marcar).timeout(_timeout);
  }
  return criados;
}

// ---------------------------------------------------------------------------------------------
// Card "Ponto não confirmado"
// ---------------------------------------------------------------------------------------------

class _Reg {
  _Reg(this.docId, this.quando);
  final String? docId;
  DateTime quando;
}

class _Grupo {
  _Grupo(this.escalaId, this.dia, {this.entrada, this.saida});
  final String escalaId;
  final DateTime dia;
  _Reg? entrada;
  _Reg? saida;
}

class PontosNaoConfirmados extends StatefulWidget {
  const PontosNaoConfirmados({
    super.key,
    required this.matricula,
    required this.onAlterou,
  });

  final String matricula;

  /// Chamado depois de confirmar/editar/cancelar, para a tela recarregar o estado do botão.
  final VoidCallback onAlterou;

  @override
  State<PontosNaoConfirmados> createState() => _PontosNaoConfirmadosState();
}

class _PontosNaoConfirmadosState extends State<PontosNaoConfirmados> {
  // Só no modo de teste: um exemplo de ponto automático para ver o card.
  late List<_Grupo> _demo = kDemo
      ? [
          _Grupo(
            'demo',
            DateTime.now().subtract(const Duration(days: 1)),
            entrada: _Reg(null, _hoje(-1, 9, 0)),
            saida: _Reg(null, _hoje(-1, 18, 0)),
          ),
        ]
      : [];

  static DateTime _hoje(int dias, int h, int m) {
    final d = DateTime.now().add(Duration(days: dias));
    return DateTime(d.year, d.month, d.day, h, m);
  }

  List<_Grupo> _grupos(QuerySnapshot<Map<String, dynamic>> s) {
    final mapa = <String, _Grupo>{};
    for (final d in s.docs) {
      final m = d.data();
      final ts = m['timestamp'];
      if (ts is! Timestamp) continue;
      final quando = ts.toDate();
      final id = (m['escalaId'] ?? d.id).toString();
      final g = mapa.putIfAbsent(id, () => _Grupo(id, DateTime(quando.year, quando.month, quando.day)));
      final reg = _Reg(d.id, quando);
      if (m['tipo'] == 'ENTRAR') {
        g.entrada = reg;
      } else {
        g.saida = reg;
      }
    }
    final lista = mapa.values.toList()
      ..sort((a, b) => (b.entrada?.quando ?? b.saida!.quando).compareTo(a.entrada?.quando ?? a.saida!.quando));
    return lista;
  }

  void _aviso(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto), backgroundColor: Paleta.sucesso));
  }

  Future<void> _confirmar(_Grupo g) async {
    if (kDemo) {
      setState(() => _demo = _demo.where((x) => x != g).toList());
      _aviso('Modo teste: nada foi gravado.');
      return;
    }
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    for (final r in [g.entrada, g.saida]) {
      if (r?.docId != null) {
        batch.update(db.collection('pontos').doc(r!.docId), {
          'provisorio': false,
          'confirmadoEm': FieldValue.serverTimestamp(),
        });
      }
    }
    await batch.commit().timeout(_timeout);
    _aviso('Ponto confirmado.');
    widget.onAlterou();
  }

  Future<void> _cancelar(_Grupo g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancelar ponto?'),
        content: const Text('Use quando você não trabalhou nesse dia. O registro automático será apagado.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Cancelar ponto')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (kDemo) {
      setState(() => _demo = _demo.where((x) => x != g).toList());
      _aviso('Modo teste: nada foi gravado.');
      return;
    }
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    for (final r in [g.entrada, g.saida]) {
      if (r?.docId != null) batch.delete(db.collection('pontos').doc(r!.docId));
    }
    await batch.commit().timeout(_timeout);
    _aviso('Ponto cancelado.');
    widget.onAlterou();
  }

  Future<void> _editar(_Grupo g) async {
    TimeOfDay? ent = g.entrada == null ? null : TimeOfDay.fromDateTime(g.entrada!.quando);
    TimeOfDay? sai = g.saida == null ? null : TimeOfDay.fromDateTime(g.saida!.quando);
    final salvar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Editar horários'),
          content: Row(
            children: [
              if (ent != null)
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.login, size: 18),
                    label: Text(formatarHora(ent!)),
                    onPressed: () async {
                      final h = await escolherHora(ctx, ent!, 'Horário de entrada');
                      if (h != null) setD(() => ent = h);
                    },
                  ),
                ),
              if (ent != null && sai != null) const SizedBox(width: 8),
              if (sai != null)
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.logout, size: 18),
                    label: Text(formatarHora(sai!)),
                    onPressed: () async {
                      final h = await escolherHora(ctx, sai!, 'Horário de saída');
                      if (h != null) setD(() => sai = h);
                    },
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (salvar != true || !mounted) return;

    DateTime comHora(DateTime base, TimeOfDay t) => DateTime(base.year, base.month, base.day, t.hour, t.minute);
    if (g.entrada != null && g.saida != null && ent != null && sai != null) {
      final e = comHora(g.entrada!.quando, ent!);
      final s = comHora(g.saida!.quando, sai!);
      if (!s.isAfter(e)) {
        _aviso('A saída precisa ser depois da entrada.');
        return;
      }
    }
    if (kDemo) {
      setState(() => _demo = _demo.where((x) => x != g).toList());
      _aviso('Modo teste: nada foi gravado.');
      return;
    }
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    void atualiza(_Reg? r, TimeOfDay? t) {
      if (r?.docId == null || t == null) return;
      final q = comHora(r!.quando, t);
      batch.update(db.collection('pontos').doc(r.docId), {
        'hora': _hhmmss(q),
        'timestamp': Timestamp.fromDate(q),
        'provisorio': false,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }

    atualiza(g.entrada, ent);
    atualiza(g.saida, sai);
    await batch.commit().timeout(_timeout);
    _aviso('Horários atualizados.');
    widget.onAlterou();
  }

  @override
  Widget build(BuildContext context) {
    if (kDemo) return _corpo(_demo);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('pontos')
          .where('matricula', isEqualTo: widget.matricula)
          .where('provisorio', isEqualTo: true)
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        return _corpo(_grupos(snap.data!));
      },
    );
  }

  Widget _corpo(List<_Grupo> grupos) {
    if (grupos.isEmpty) return const SizedBox.shrink();
    // O mais recente aparece no card; um novo ponto não confirmado sobrepõe o anterior.
    final g = grupos.first;
    final outros = grupos.length - 1;
    final estilo = GoogleFonts.dmSans(fontSize: 14, color: Paleta.tinta);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Paleta.superficie,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(color: Paleta.tinta.withValues(alpha: 0.06), blurRadius: 24, offset: const Offset(0, 8)),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.pending_actions_outlined, size: 20, color: Paleta.pessegoEscuro),
                const SizedBox(width: 8),
                Text('Ponto não confirmado',
                    style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 4),
            Text('Registrado automaticamente · escala de ${_dataCurta(g.dia)}',
                style: GoogleFonts.dmSans(fontSize: 13, color: Paleta.tintaSuave)),
            const SizedBox(height: 12),
            if (g.entrada != null) Text('Entrada  ${formatarHora(TimeOfDay.fromDateTime(g.entrada!.quando))}', style: estilo),
            if (g.saida != null) Text('Saída  ${formatarHora(TimeOfDay.fromDateTime(g.saida!.quando))}', style: estilo),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: () => _confirmar(g), child: const Text('Confirmar')),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: () => _editar(g), child: const Text('Editar'))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton(onPressed: () => _cancelar(g), child: const Text('Cancelar'))),
              ],
            ),
            if (outros > 0) ...[
              const SizedBox(height: 10),
              Text(
                outros == 1
                    ? 'Há mais 1 ponto não confirmado. Ajuste pelo botão Editar ponto.'
                    : 'Há mais $outros pontos não confirmados. Ajuste pelo botão Editar ponto.',
                style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.tintaSuave),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Tela da escala (calendário)
// ---------------------------------------------------------------------------------------------

class EscalaPage extends StatefulWidget {
  const EscalaPage({super.key, required this.nome, required this.matricula});

  final String nome;
  final String matricula;

  @override
  State<EscalaPage> createState() => _EscalaPageState();
}

class _EscalaPageState extends State<EscalaPage> {
  late DateTime _mes = DateTime(DateTime.now().year, DateTime.now().month);
  late Stream<List<ItemEscala>> _stream = Escalas.mes(_mes);
  List<PessoaEscala> _pessoas = [];
  List<ItemEscala> _itens = const [];

  static const _meses = [
    'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho',
    'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro',
  ];

  @override
  void initState() {
    super.initState();
    Escalas.pessoas().then((p) {
      if (mounted) setState(() => _pessoas = p);
    });
  }

  void _mudarMes(int delta) {
    setState(() {
      _mes = DateTime(_mes.year, _mes.month + delta);
      _stream = Escalas.mes(_mes);
    });
  }

  void _aviso(String texto, Color cor) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto), backgroundColor: cor));
  }

  Future<void> _declararFerias() async {
    final r = await showDialog<_PedidoFerias>(
      context: context,
      builder: (_) => _DialogoFerias(
        pessoas: _pessoas,
        inicial: _mes,
      ),
    );
    if (r == null) return;
    try {
      final n = await Escalas.declararFerias(r.pessoa, r.inicio, r.fim);
      _aviso('Férias de ${r.pessoa.nome} marcadas na escala ($n dias).', Paleta.sucesso);
    } catch (e) {
      _aviso('Não foi possível marcar as férias: $e', Paleta.alerta);
    }
  }

  Future<void> _fecharEscala() async {
    try {
      await compartilharEscalaMes(_mes, _itens, _pessoas);
      _aviso('Planilha da escala gerada.', Paleta.sucesso);
    } catch (e) {
      _aviso('Falha ao gerar a planilha: $e', Paleta.alerta);
    }
  }

  Future<void> _abrirDia(DateTime dia) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Paleta.superficie,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (ctx) => _FolhaDia(dia: dia, pessoas: _pessoas),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hoje = DateTime.now();
    final primeiro = DateTime(_mes.year, _mes.month, 1);
    final diasNoMes = DateTime(_mes.year, _mes.month + 1, 0).day;
    final deslocamento = primeiro.weekday % 7; // domingo = 0
    const sem = ['D', 'S', 'T', 'Q', 'Q', 'S', 'S'];

    return Scaffold(
      appBar: AppBar(title: const Text('Escala')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: StreamBuilder<List<ItemEscala>>(
          stream: _stream,
          builder: (context, snap) {
            final itens = snap.data ?? const <ItemEscala>[];
            _itens = itens;
            final porDia = <String, int>{};
            final feriasDia = <String, int>{};
            for (final i in itens) {
              final mapa = i.ferias ? feriasDia : porDia;
              mapa[i.data] = (mapa[i.data] ?? 0) + 1;
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(onPressed: () => _mudarMes(-1), icon: const Icon(Icons.chevron_left)),
                    Text('${_meses[_mes.month - 1]} de ${_mes.year}',
                        style: GoogleFonts.dmSans(fontSize: 17, fontWeight: FontWeight.w700)),
                    IconButton(onPressed: () => _mudarMes(1), icon: const Icon(Icons.chevron_right)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final s in sem)
                      Expanded(
                        child: Center(
                          child: Text(s,
                              style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.tintaSuave)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 7,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  children: [
                    for (var i = 0; i < deslocamento; i++) const SizedBox.shrink(),
                    for (var d = 1; d <= diasNoMes; d++)
                      _celula(DateTime(_mes.year, _mes.month, d), hoje, porDia, feriasDia),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  'Toque em um dia para combinar quem trabalha e em que horário. '
                  'Quem não for marcado fica de folga. A escala é compartilhada: todos podem editar.',
                  style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.tintaSuave),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: _declararFerias,
                  icon: const Icon(Icons.flight_outlined),
                  label: const Text('Declarar férias'),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _fecharEscala,
                  icon: const Icon(Icons.table_view),
                  label: const Text('Fechar escala'),
                ),
              ],
            );
          },
            ),
          ),
        ),
      ),
    );
  }

  Widget _celula(DateTime dia, DateTime hoje, Map<String, int> porDia, Map<String, int> feriasDia) {
    final ehHoje = dia.year == hoje.year && dia.month == hoje.month && dia.day == hoje.day;
    final qtd = porDia[chaveDia(dia)] ?? 0;
    final qtdFerias = feriasDia[chaveDia(dia)] ?? 0;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _abrirDia(dia),
      child: Container(
        decoration: BoxDecoration(
          color: ehHoje
              ? Paleta.tinta
              : (qtd > 0
                  ? Paleta.bege
                  : (qtdFerias > 0 ? const Color(0xFFFFF2CC) : Colors.transparent)),
          borderRadius: BorderRadius.circular(18),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${dia.day}',
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: qtd > 0 || ehHoje ? FontWeight.w700 : FontWeight.w500,
                color: ehHoje ? Colors.white : Paleta.tinta,
              ),
            ),
            const SizedBox(height: 2),
            if (qtd > 0 || qtdFerias > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (qtd > 0)
                    Text(
                      '$qtd',
                      style: GoogleFonts.dmSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: ehHoje ? Colors.white70 : Paleta.pessegoEscuro,
                      ),
                    ),
                  if (qtdFerias > 0)
                    Icon(
                      Icons.flight,
                      size: 11,
                      color: ehHoje ? Colors.white70 : const Color(0xFFB7791F),
                    ),
                ],
              )
            else
              const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

class _FolhaDia extends StatefulWidget {
  const _FolhaDia({required this.dia, required this.pessoas});

  final DateTime dia;
  final List<PessoaEscala> pessoas;

  @override
  State<_FolhaDia> createState() => _FolhaDiaState();
}

class _FolhaDiaState extends State<_FolhaDia> {
  late final Stream<List<ItemEscala>> _stream = Escalas.mes(widget.dia);
  static const _diasSemana = [
    'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira', 'sexta-feira', 'sábado', 'domingo',
  ];

  void _erro(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Não foi possível salvar: $e'), backgroundColor: Paleta.alerta),
    );
  }

  Future<void> _editar(ItemEscala? atual, {Set<String> ocupadas = const {}}) async {
    final r = await showDialog<ItemEscala>(
      context: context,
      builder: (_) => _DialogoItem(
        dia: widget.dia,
        pessoas: widget.pessoas.where((p) => !ocupadas.contains(p.matricula)).toList(),
        atual: atual,
      ),
    );
    if (r == null) return;
    try {
      await Escalas.salvar(r);
    } catch (e) {
      _erro(e);
    }
  }

  Future<void> _excluir(ItemEscala i) async {
    try {
      await Escalas.excluir(i);
    } catch (e) {
      _erro(e);
    }
  }

  /// Mostra o período de férias da pessoa e permite alterar ou remover.
  Future<void> _gerenciarFerias(ItemEscala item) async {
    try {
      final todas = await Escalas.feriasDe(item.matricula);
      final bloco = blocoDeFerias(todas, item.data);
      if (bloco.isEmpty || !mounted) return;
      final ini = _diaDeChave(bloco.first.data)!;
      final fim = _diaDeChave(bloco.last.data)!;
      final acao = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Férias de ${item.nome}'),
          content: Text('${dataBr(ini)} a ${dataBr(fim)} (${bloco.length} dias corridos)'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop('remover'), child: const Text('Remover')),
            TextButton(onPressed: () => Navigator.of(ctx).pop('alterar'), child: const Text('Alterar período')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Fechar')),
          ],
        ),
      );
      if (acao == null || !mounted) return;
      final pessoa = PessoaEscala(item.nome, item.matricula);
      if (acao == 'remover') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Remover férias?'),
            content: Text('${item.nome} deixa de constar de férias de ${dataBr(ini)} a ${dataBr(fim)}.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
              TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Remover')),
            ],
          ),
        );
        if (ok == true) await Escalas.removerVarios(bloco);
      } else {
        final r = await showDialog<_PedidoFerias>(
          context: context,
          builder: (_) => _DialogoFerias(
            pessoas: [pessoa],
            inicial: ini,
            titulo: 'Alterar férias',
            pessoaInicial: pessoa,
            inicioInicial: ini,
            fimInicial: fim,
          ),
        );
        if (r != null) {
          await Escalas.removerVarios(bloco);
          await Escalas.declararFerias(r.pessoa, r.inicio, r.fim);
        }
      }
    } catch (e) {
      _erro(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chave = chaveDia(widget.dia);
    final titulo = '${_diasSemana[widget.dia.weekday - 1]}, ${_dataCurta(widget.dia)}';
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 24, 24, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: StreamBuilder<List<ItemEscala>>(
          stream: _stream,
          builder: (context, snap) {
            final doDia = (snap.data ?? const <ItemEscala>[]).where((i) => i.data == chave).toList()
              ..sort((a, b) => a.chegada.compareTo(b.chegada));
            final itens = doDia.where((i) => !i.ferias).toList(); // quem trabalha
            final emFerias = doDia.where((i) => i.ferias).toList();
            final escalados = doDia.map((e) => e.matricula).toSet();
            final folga = [
              for (final p in widget.pessoas)
                if (!escalados.contains(p.matricula)) p.nome,
            ];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titulo, style: GoogleFonts.dmSans(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                if (itens.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('Ninguém escalado ainda.',
                        style: GoogleFonts.dmSans(color: Paleta.tintaSuave)),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final i in itens)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(i.nome, style: GoogleFonts.dmSans(fontWeight: FontWeight.w600)),
                            subtitle: Text('${i.chegada} → ${i.saida}'),
                            onTap: () => _editar(i, ocupadas: doDia.where((e) => e.matricula != i.matricula).map((e) => e.matricula).toSet()),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Remover',
                              onPressed: () => _excluir(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (emFerias.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final i in emFerias)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF2CC),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        leading: const Icon(Icons.flight, color: Color(0xFFB7791F)),
                        title: Text(i.nome, style: GoogleFonts.dmSans(fontWeight: FontWeight.w600)),
                        subtitle: const Text('De férias · toque para alterar ou remover'),
                        trailing: const Icon(Icons.edit_outlined, size: 18),
                        onTap: () => _gerenciarFerias(i),
                      ),
                    ),
                ],
                if (folga.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Folga: ${folga.join(', ')}',
                    style: GoogleFonts.dmSans(fontSize: 13, color: Paleta.tintaSuave),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _editar(null, ocupadas: escalados),
                    icon: const Icon(Icons.add),
                    label: const Text('Adicionar pessoa'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DialogoItem extends StatefulWidget {
  const _DialogoItem({required this.dia, required this.pessoas, this.atual});

  final DateTime dia;
  final List<PessoaEscala> pessoas;
  final ItemEscala? atual;

  @override
  State<_DialogoItem> createState() => _DialogoItemState();
}

class _DialogoItemState extends State<_DialogoItem> {
  PessoaEscala? _pessoa;
  TimeOfDay? _chegada;
  TimeOfDay? _saida;
  String? _erro;

  @override
  void initState() {
    super.initState();
    final a = widget.atual;
    if (a != null) {
      for (final p in widget.pessoas) {
        if (p.matricula == a.matricula) _pessoa = p;
      }
      _pessoa ??= PessoaEscala(a.nome, a.matricula);
      _chegada = _horaDe(a.chegada);
      _saida = _horaDe(a.saida);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pessoas = [...widget.pessoas];
    if (_pessoa != null && !pessoas.any((p) => p.matricula == _pessoa!.matricula)) pessoas.add(_pessoa!);
    return AlertDialog(
      title: Text(widget.atual == null ? 'Escalar pessoa' : 'Editar escala'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _pessoa?.matricula,
            decoration: const InputDecoration(labelText: 'Quem vai'),
            items: [
              for (final p in pessoas) DropdownMenuItem(value: p.matricula, child: Text(p.nome)),
            ],
            onChanged: (v) => setState(() => _pessoa = pessoas.firstWhere((p) => p.matricula == v)),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                  icon: const Icon(Icons.login, size: 18),
                  label: Text(_chegada == null ? 'Chegada' : formatarHora(_chegada!)),
                  onPressed: () async {
                    final h = await escolherHora(
                        context, _chegada ?? const TimeOfDay(hour: 9, minute: 0), 'Horário de chegada');
                    if (h != null) setState(() => _chegada = h);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                  icon: const Icon(Icons.logout, size: 18),
                  label: Text(_saida == null ? 'Saída' : formatarHora(_saida!)),
                  onPressed: () async {
                    final h = await escolherHora(
                        context, _saida ?? const TimeOfDay(hour: 18, minute: 0), 'Previsão de saída');
                    if (h != null) setState(() => _saida = h);
                  },
                ),
              ),
            ],
          ),
          if (_erro != null) ...[
            const SizedBox(height: 10),
            Text(_erro!, style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.alerta)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        TextButton(
          onPressed: () {
            if (_pessoa == null || _chegada == null || _saida == null) {
              setState(() => _erro = 'Escolha a pessoa, a chegada e a previsão de saída.');
              return;
            }
            Navigator.of(context).pop(ItemEscala(
              id: widget.atual?.id,
              data: chaveDia(widget.dia),
              matricula: _pessoa!.matricula,
              nome: _pessoa!.nome,
              chegada: formatarHora(_chegada!),
              saida: formatarHora(_saida!),
            ));
          },
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

class _PedidoFerias {
  const _PedidoFerias(this.pessoa, this.inicio, this.fim);
  final PessoaEscala pessoa;
  final DateTime inicio;
  final DateTime fim;
}

class _DialogoFerias extends StatefulWidget {
  const _DialogoFerias({
    required this.pessoas,
    required this.inicial,
    this.titulo = 'Declarar férias',
    this.pessoaInicial,
    this.inicioInicial,
    this.fimInicial,
  });

  final List<PessoaEscala> pessoas;
  final DateTime inicial;
  final String titulo;
  final PessoaEscala? pessoaInicial;
  final DateTime? inicioInicial;
  final DateTime? fimInicial;

  @override
  State<_DialogoFerias> createState() => _DialogoFeriasState();
}

class _DialogoFeriasState extends State<_DialogoFerias> {
  PessoaEscala? _pessoa;
  DateTime? _inicio;
  DateTime? _fim;
  int? _dias; // 15 ou 20; vira null se o fim for ajustado à mão
  String? _erro;

  @override
  void initState() {
    super.initState();
    final p = widget.pessoaInicial;
    if (p != null) {
      for (final x in widget.pessoas) {
        if (x.matricula == p.matricula) _pessoa = x;
      }
    }
    _inicio = widget.inicioInicial;
    _fim = widget.fimInicial;
  }

  String _fmt(DateTime d) => dataBr(d);

  /// Dias corridos contando o dia de início: 15 dias a partir de 01/02 terminam em 15/02.
  void _recalcularFim() {
    if (_inicio != null && _dias != null) {
      _fim = DateTime(_inicio!.year, _inicio!.month, _inicio!.day + _dias! - 1);
    }
  }

  Future<DateTime?> _escolher(DateTime? atual, DateTime minimo, String ajuda) {
    final hoje = DateTime.now();
    return showDatePicker(
      context: context,
      initialDate: atual ?? (minimo.isAfter(hoje) ? minimo : hoje),
      firstDate: DateTime(hoje.year - 1),
      lastDate: DateTime(hoje.year + 2, 12, 31),
      helpText: ajuda,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _pessoa?.matricula,
            decoration: const InputDecoration(labelText: 'Quem'),
            items: [for (final p in widget.pessoas) DropdownMenuItem(value: p.matricula, child: Text(p.nome))],
            onChanged: (v) => setState(() => _pessoa = widget.pessoas.firstWhere((p) => p.matricula == v)),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.flight_takeoff, size: 18),
              label: Text(_inicio == null ? 'Início das férias' : _fmt(_inicio!)),
              onPressed: () async {
                final d = await _escolher(_inicio, widget.inicial, 'Primeiro dia de férias');
                if (d == null) return;
                setState(() {
                  _inicio = d;
                  _recalcularFim();
                });
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final n in const [15, 20]) ...[
                Expanded(
                  child: ChoiceChip(
                    label: SizedBox(width: double.infinity, child: Text('$n dias', textAlign: TextAlign.center)),
                    selected: _dias == n,
                    showCheckmark: false,
                    selectedColor: Paleta.tinta,
                    backgroundColor: Paleta.bege,
                    side: BorderSide.none,
                    labelStyle: GoogleFonts.dmSans(
                      fontWeight: FontWeight.w600,
                      color: _dias == n ? Colors.white : Paleta.tinta,
                    ),
                    onSelected: (_) => setState(() {
                      _dias = n;
                      _recalcularFim();
                    }),
                  ),
                ),
                if (n == 15) const SizedBox(width: 8),
              ],
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.flight_land, size: 18),
              label: Text(_fim == null ? 'Fim das férias' : _fmt(_fim!)),
              onPressed: () async {
                final d = await _escolher(_fim, _inicio ?? widget.inicial, 'Último dia de férias');
                if (d != null) {
                  setState(() {
                    _fim = d;
                    _dias = null; // ajuste manual
                  });
                }
              },
            ),
          ),
          if (_inicio != null && _fim != null && !_fim!.isBefore(_inicio!)) ...[
            const SizedBox(height: 8),
            Text(
              '${_fim!.difference(_inicio!).inDays + 1} dias corridos',
              style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.tintaSuave),
            ),
          ],
          if (_erro != null) ...[
            const SizedBox(height: 10),
            Text(_erro!, style: GoogleFonts.dmSans(fontSize: 12, color: Paleta.alerta)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        TextButton(
          onPressed: () {
            if (_pessoa == null || _inicio == null || _fim == null) {
              setState(() => _erro = 'Escolha a pessoa, o início e o fim.');
              return;
            }
            if (_fim!.isBefore(_inicio!)) {
              setState(() => _erro = 'O fim não pode ser antes do início.');
              return;
            }
            if (_fim!.difference(_inicio!).inDays > 120) {
              setState(() => _erro = 'Período muito longo (máximo de 120 dias por vez).');
              return;
            }
            Navigator.of(context).pop(_PedidoFerias(_pessoa!, _inicio!, _fim!));
          },
          child: const Text('Marcar férias'),
        ),
      ],
    );
  }
}
