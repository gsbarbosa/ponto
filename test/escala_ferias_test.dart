import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ponto_app/escala.dart';
import 'package:ponto_app/tema.dart';

// Rodar com: flutter test --dart-define=DEMO=true
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('férias entram na escala e os demais ficam de folga', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: temaSuave(),
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const EscalaPage(nome: 'Teste', matricula: '999'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Declarar férias'));
    await tester.tap(find.text('Declarar férias'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Quem'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Luiz').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Início das férias'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    // 20 dias corridos a partir de hoje: o fim é calculado (hoje + 19) e aparece no botão
    await tester.tap(find.text('20 dias'));
    await tester.pumpAndSettle();
    final hoje = DateTime.now();
    final fim = DateTime(hoje.year, hoje.month, hoje.day + 19);
    expect(find.text(dataBr(fim)), findsOneWidget);
    expect(find.text('20 dias corridos'), findsOneWidget);

    // trocar para 15 dias recalcula
    await tester.tap(find.text('15 dias'));
    await tester.pumpAndSettle();
    expect(find.text(dataBr(DateTime(hoje.year, hoje.month, hoje.day + 14))), findsOneWidget);
    expect(find.text('15 dias corridos'), findsOneWidget);

    await tester.tap(find.text('Marcar férias'));
    await tester.pumpAndSettle();

    // abre o dia de hoje
    await tester.tap(find.text('${DateTime.now().day}').first);
    await tester.pumpAndSettle();
    expect(find.text('Luiz'), findsOneWidget);
    // férias aparecem separadas de quem está escalado, e a pessoa não consta como folga
    expect(find.textContaining('De férias'), findsOneWidget);
    expect(find.text('Ninguém escalado ainda.'), findsOneWidget);
    final folga = tester.widget<Text>(find.textContaining('Folga:'));
    expect(folga.data, isNot(contains('Luiz')));
    expect(folga.data, contains('Ana'));

    // gerenciar: abre o período e remove
    await tester.tap(find.textContaining('De férias'));
    await tester.pumpAndSettle();
    expect(find.text('Férias de Luiz'), findsOneWidget);
    expect(find.textContaining('15 dias corridos'), findsOneWidget);
    await tester.tap(find.text('Remover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover'));
    await tester.pumpAndSettle();
    expect(find.textContaining('De férias'), findsNothing);
    final folga2 = tester.widget<Text>(find.textContaining('Folga:'));
    expect(folga2.data, contains('Luiz'));
  });
}
