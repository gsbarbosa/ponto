import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Paleta "preto e branco" no estilo Instagram. As únicas cores vivas são as do aro
/// em gradiente do botão de ponto (`storyGradient`) e de alguns avisos.
/// Os nomes antigos (salvia, pessego…) foram mantidos para não mexer no resto do código.
class Paleta {
  Paleta._();

  // Neutros
  static const fundo = Color(0xFFFAFAFA);
  static const superficie = Colors.white; // cartões, campos, diálogos
  static const bege = Color(0xFFEFEFEF); // botões secundários
  static const linha = Color(0xFFDBDBDB); // bordas e divisores
  static const tinta = Color(0xFF262626); // texto principal
  static const tintaSuave = Color(0xFF737373); // texto secundário

  // Cor 1: verde-sálvia (primária, "entrar")
  static const salvia = Color(0xFF262626); // botão principal (preto)
  static const salviaEscura = Color(0xFF262626); // links, foco e ícones

  // Cor 2: pêssego (secundária, "sair" e avisos)
  static const pessego = Color(0xFFEFEFEF);
  static const pessegoEscuro = Color(0xFFD62976); // rosa do Instagram (avisos)

  // Mensagens (SnackBar): tons mais fortes das mesmas famílias para o texto branco ter contraste.
  static const sucesso = Color(0xFF262626);
  static const aviso = Color(0xFFD9661A);
  static const alerta = Color(0xFFED4956);

  /// Aro do botão quando a pessoa está dentro (vermelho do Instagram: "ativo").
  static const ativo = Color(0xFFED4956);
}

ThemeData temaSuave() {
  final base = ThemeData.light(useMaterial3: true);
  final texto = GoogleFonts.dmSansTextTheme(base.textTheme).apply(
    bodyColor: Paleta.tinta,
    displayColor: Paleta.tinta,
  );

  const raioCampo = 20.0;
  OutlineInputBorder borda(Color cor, [double largura = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(raioCampo),
        borderSide: BorderSide(color: cor, width: largura),
      );

  final pilula = RoundedRectangleBorder(borderRadius: BorderRadius.circular(40));

  return base.copyWith(
    scaffoldBackgroundColor: Paleta.fundo,
    textTheme: texto,
    colorScheme: const ColorScheme.light(
      primary: Paleta.salvia,
      onPrimary: Colors.white,
      secondary: Paleta.pessego,
      onSecondary: Paleta.tinta,
      surface: Paleta.superficie,
      onSurface: Paleta.tinta,
      surfaceContainerHighest: Paleta.bege,
      outline: Paleta.linha,
      error: Paleta.alerta,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Paleta.fundo,
      foregroundColor: Paleta.tinta,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: GoogleFonts.dmSans(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: Paleta.tinta,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Paleta.salvia,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Paleta.bege,
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        shape: pilula,
        elevation: 0,
        textStyle: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: Paleta.bege,
        foregroundColor: Paleta.tinta,
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        side: BorderSide.none,
        shape: pilula,
        textStyle: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Paleta.salviaEscura,
        shape: pilula,
        textStyle: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: Paleta.tintaSuave),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Paleta.superficie,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      labelStyle: GoogleFonts.dmSans(color: Paleta.tintaSuave),
      floatingLabelStyle: GoogleFonts.dmSans(color: Paleta.salviaEscura),
      border: borda(Paleta.linha),
      enabledBorder: borda(Paleta.linha),
      focusedBorder: borda(Paleta.salviaEscura, 1.6),
      errorBorder: borda(Paleta.alerta),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Paleta.superficie,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
      titleTextStyle: GoogleFonts.dmSans(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: Paleta.tinta,
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: Paleta.superficie,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
      todayBorder: const BorderSide(color: Paleta.salviaEscura),
      todayForegroundColor: const WidgetStatePropertyAll(Paleta.salviaEscura),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: Paleta.superficie,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
      hourMinuteColor: Paleta.bege,
      hourMinuteTextColor: Paleta.tinta,
      hourMinuteShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      dialBackgroundColor: Paleta.bege,
      dialHandColor: Paleta.tinta,
      dialTextColor: Paleta.tinta,
      entryModeIconColor: Paleta.tintaSuave,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentTextStyle: GoogleFonts.dmSans(color: Colors.white, fontSize: 14),
      insetPadding: const EdgeInsets.all(16),
    ),
    dividerTheme: const DividerThemeData(color: Paleta.linha, thickness: 1),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Paleta.salviaEscura),
  );
}
