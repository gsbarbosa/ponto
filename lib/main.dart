import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_options.dart';
import 'app_update.dart';
import 'demo.dart';
import 'escala.dart';
import 'planilha_pontos.dart';
import 'registro_retroativo.dart';
import 'tema.dart';

const _kBackground = Paleta.fundo;
const _kGrayText = Paleta.tintaSuave;
const _firestoreTimeout = Duration(seconds: 12);
const _registroTimeout = Duration(seconds: 20);
const _authTimeout = Duration(seconds: 12);

const _kPrefsLogado = 'ponto_logado';
const _kPrefsNome = 'ponto_nome';
const _kPrefsCodigo = 'ponto_codigo';
const _kPrefsTrocaSenha = 'ponto_troca_senha';
const _senhaInicialFuncionario = 'teatrofeluma';
const _senhaInicialAdmin = 'teatrofelumaadmin';
const _kColecaoSegurancaUsuarios = 'seguranca_usuarios';
// (Reservado) Se quiser reintroduzir fechamentos no futuro.
const _kColecaoFechamentos = 'fechamentos';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const PontoApp());
}

class PontoApp extends StatelessWidget {
  const PontoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ponto',
      theme: temaSuave(),
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: kDemo ? (context, child) => DemoBar(child: child ?? const SizedBox.shrink()) : null,
      home: const AppShell(),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  static const _intervaloChecagemAtualizacao = Duration(minutes: 15);
  Timer? _timerAtualizacao;
  bool _sessaoCarregada = false;
  bool _logado = false;
  bool _precisaTrocarSenha = false;
  String _nome = '';
  String _codigo = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _carregarSessao();
    // Ao abrir o app: se houver versão nova, atualiza sozinho.
    _iniciarChecagemAtualizacao();
  }

  /// Checa agora e depois a cada 15 min, só enquanto o app está em primeiro plano
  /// (em segundo plano o timer é cancelado para não gastar bateria nem dados).
  void _iniciarChecagemAtualizacao() {
    _verificarAtualizacao();
    _timerAtualizacao?.cancel();
    _timerAtualizacao = Timer.periodic(
      _intervaloChecagemAtualizacao,
      (_) => _verificarAtualizacao(),
    );
  }

  @override
  void dispose() {
    _timerAtualizacao?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Usuário voltou ao app (PWA instalado volta do segundo plano): checa de novo.
      _iniciarChecagemAtualizacao();
    } else if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _timerAtualizacao?.cancel();
      _timerAtualizacao = null;
    }
  }

  /// Não recarrega no meio de um registro de ponto sendo salvo nem com uma janela
  /// (diálogo, tela por cima) aberta; nesses casos tenta de novo na próxima checagem.
  bool _podeAtualizarAgora() {
    if (operacoesCriticasEmAndamento > 0) return false;
    return ModalRoute.of(context)?.isCurrent ?? true;
  }

  Future<void> _verificarAtualizacao() async {
    final remoto = await versaoNovaDisponivel();
    if (remoto == null || !mounted || !_podeAtualizarAgora()) return;
    if (await autorizarAtualizacaoAutomatica(remoto)) {
      await forceReload();
    }
  }

  Future<void> _carregarSessao() async {
    final prefs = await SharedPreferences.getInstance();
    final logado = prefs.getBool(_kPrefsLogado) ?? false;
    final nome = prefs.getString(_kPrefsNome) ?? '';
    final codigo = prefs.getString(_kPrefsCodigo) ?? '';
    final precisaTrocarSenha = prefs.getBool(_kPrefsTrocaSenha) ?? false;

    if (!mounted) return;
    setState(() {
      _sessaoCarregada = true;
      _logado = logado && nome.isNotEmpty && codigo.isNotEmpty;
      _nome = nome;
      _codigo = codigo;
      _precisaTrocarSenha = precisaTrocarSenha;
    });
  }

  Future<void> _onLogin({
    required String nome,
    required String codigo,
    required bool precisaTrocarSenha,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPrefsLogado, true);
    await prefs.setString(_kPrefsNome, nome.trim());
    await prefs.setString(_kPrefsCodigo, codigo.trim());
    await prefs.remove('ponto_admin'); // resquício do perfil de administrador
    await prefs.setBool(_kPrefsTrocaSenha, precisaTrocarSenha);

    if (!mounted) return;
    setState(() {
      _logado = true;
      _nome = nome.trim();
      _codigo = codigo.trim();
      _precisaTrocarSenha = precisaTrocarSenha;
    });
  }

  Future<void> _logout() async {
    await FirebaseAuth.instance.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kPrefsLogado);
    await prefs.remove(_kPrefsNome);
    await prefs.remove(_kPrefsCodigo);
    await prefs.remove('ponto_admin');
    await prefs.remove(_kPrefsTrocaSenha);

    if (!mounted) return;
    setState(() {
      _logado = false;
      _nome = '';
      _codigo = '';
      _precisaTrocarSenha = false;
    });
  }

  Future<void> _marcarSenhaAtualizada() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPrefsTrocaSenha, false);
    if (!mounted) return;
    setState(() {
      _precisaTrocarSenha = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!kDemo) return _buildReal(context);
    // Modo de teste (preview): abre a tela do funcionário sem login.
    return ValueListenableBuilder<String?>(
      valueListenable: demoModo,
      builder: (context, modo, _) {
        Future<void> sair() async => demoModo.value = null;
        if (modo == 'func') {
          return PontoPage(nome: 'Funcionário Teste', codigo: '999', onLogout: sair);
        }
        return _buildReal(context);
      },
    );
  }

  Widget _buildReal(BuildContext context) {
    if (!_sessaoCarregada) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (!_logado) {
      return LoginPage(onLogin: _onLogin);
    }
    if (_precisaTrocarSenha) {
      return ChangePasswordPage(
        onSenhaAtualizada: _marcarSenhaAtualizada,
        onLogout: _logout,
      );
    }
    return PontoPage(nome: _nome, codigo: _codigo, onLogout: _logout);
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin});

  final Future<void> Function({
    required String nome,
    required String codigo,
    required bool precisaTrocarSenha,
  }) onLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _nomeController = TextEditingController();
  final _codigoController = TextEditingController();
  final _senhaController = TextEditingController();
  bool _entrando = false;

  @override
  void initState() {
    super.initState();
    _codigoController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _nomeController.dispose();
    _codigoController.dispose();
    _senhaController.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    if (_entrando) return;

    final nome = _nomeController.text.trim();
    final codigo = _codigoController.text.trim();
    final senha = _senhaController.text;

    if (nome.isEmpty || codigo.isEmpty || senha.isEmpty) {
      _showMessage('Informe nome, matrícula e senha', Paleta.aviso);
      return;
    }

    setState(() => _entrando = true);
    try {
      // Autenticação idêntica à anterior; só deixou de existir um perfil/tela de administrador.
      var precisaTrocarSenha = false;
      if (_isSenhaAdmin(senha)) {
        await _loginAdminPorMatricula(codigo, senha);
        precisaTrocarSenha = senha == _senhaInicialAdmin;
      } else {
        await _loginFuncionario(codigo, senha);
        precisaTrocarSenha = senha == _senhaInicialFuncionario;
      }
      await widget.onLogin(
        nome: nome,
        codigo: codigo,
        precisaTrocarSenha: precisaTrocarSenha,
      );
    } catch (e) {
      if (mounted) _showMessage(e.toString().replaceFirst('Exception: ', ''), Paleta.alerta);
    } finally {
      if (mounted) setState(() => _entrando = false);
    }
  }

  bool _isSenhaAdmin(String senha) => senha.toLowerCase().endsWith('admin');

  Future<void> _loginAdminPorMatricula(String codigo, String senha) async {
    final email = _emailFuncionario(codigo);
    try {
      final cred = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email, password: senha)
          .timeout(_authTimeout);
      if (cred.user == null) throw Exception('Falha ao autenticar administrador.');
    } on FirebaseAuthException catch (e) {
      if (senha != _senhaInicialAdmin) {
        throw Exception(_traduzErroAuth(e));
      }
      if (e.code == 'too-many-requests' ||
          e.code == 'invalid-email' ||
          e.code == 'operation-not-allowed' ||
          e.code == 'user-disabled') {
        throw Exception(_traduzErroAuth(e));
      }
      try {
        await FirebaseAuth.instance
            .createUserWithEmailAndPassword(email: email, password: senha)
            .timeout(_authTimeout);
      } on FirebaseAuthException catch (e2) {
        if (e2.code == 'email-already-in-use') {
          throw Exception('Senha de administrador incorreta.');
        }
        throw Exception(_traduzErroAuth(e2));
      }
    } on TimeoutException {
      throw Exception('Tempo excedido no login do administrador.');
    }
  }

  Future<void> _loginFuncionario(String codigo, String senha) async {
    final email = _emailFuncionario(codigo);
    final local = email.split('@').first;
    if (local.isEmpty) {
      throw Exception('Matrícula inválida para gerar o login.');
    }

    try {
      await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email, password: senha)
          .timeout(_authTimeout);
      return;
    } on TimeoutException {
      throw Exception('Tempo excedido no login.');
    } on FirebaseAuthException catch (e) {
      if (senha != _senhaInicialFuncionario) {
        throw Exception(_traduzErroAuth(e));
      }
      if (e.code == 'too-many-requests' ||
          e.code == 'invalid-email' ||
          e.code == 'operation-not-allowed' ||
          e.code == 'user-disabled') {
        throw Exception(_traduzErroAuth(e));
      }
      // Primeiro acesso: senha inicial — tenta criar o usuário automaticamente.
      try {
        await FirebaseAuth.instance
            .createUserWithEmailAndPassword(email: email, password: senha)
            .timeout(_authTimeout);
      } on FirebaseAuthException catch (e2) {
        if (e2.code == 'email-already-in-use') {
          throw Exception(
            'Senha incorreta. Se já alterou a senha no primeiro acesso, use a nova.',
          );
        }
        if (e2.code == 'weak-password') {
          throw Exception('A senha inicial não atende ao requisito mínimo do Firebase.');
        }
        throw Exception(_traduzErroAuth(e2));
      } on TimeoutException {
        throw Exception('Tempo excedido ao criar a conta.');
      }
    }
  }

  Future<void> _abrirRecuperacaoSenha() async {
    final matriculaController = TextEditingController(
      text: _codigoController.text.trim(),
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Recuperar senha'),
          content: TextField(
            controller: matriculaController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Matrícula',
              helperText: 'Usaremos o email interno gerado pela matrícula.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final matricula = matriculaController.text.trim();
                if (matricula.isEmpty) {
                  _showMessage('Informe a matrícula.', Paleta.aviso);
                  return;
                }
                final email = _emailFuncionario(matricula);
                try {
                  await FirebaseAuth.instance
                      .sendPasswordResetEmail(email: email)
                      .timeout(_authTimeout);
                  if (!dialogContext.mounted) return;
                  Navigator.of(dialogContext).pop();
                  _showMessage(
                    'Se a conta existir, o email de recuperação foi enviado.',
                    Colors.green,
                  );
                } on FirebaseAuthException catch (e) {
                  _showMessage(_traduzErroAuth(e), Colors.red);
                } on TimeoutException {
                  _showMessage('Tempo excedido ao solicitar recuperação.', Colors.red);
                }
              },
              child: const Text('Enviar recuperação'),
            ),
          ],
        );
      },
    );
    matriculaController.dispose();
  }

  String _traduzErroAuth(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'Email inválido.';
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
        return 'Credenciais inválidas.';
      case 'too-many-requests':
        return 'Muitas tentativas. Tente novamente em instantes.';
      default:
        return 'Falha no login: ${e.message ?? e.code}';
    }
  }

  String _emailFuncionario(String matricula) {
    final clean = matricula.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '');
    // Domínio sintético com TLD reconhecido (evita falha de validação do Auth).
    return '${clean.toLowerCase()}@ponto.app';
  }

  void _showMessage(String text, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), backgroundColor: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBackground,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _nomeController,
                    style: GoogleFonts.dmSans(color: _kGrayText),
                    decoration: _inputDecoration('Nome'),
                    onSubmitted: (_) => _entrar(),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _codigoController,
                    keyboardType: TextInputType.number,
                    style: GoogleFonts.dmSans(color: _kGrayText),
                    decoration: _inputDecoration('Matrícula'),
                    onSubmitted: (_) => _entrar(),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _senhaController,
                    obscureText: true,
                    style: GoogleFonts.dmSans(color: _kGrayText),
                    decoration: _inputDecoration('Senha'),
                    onSubmitted: (_) => _entrar(),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      onPressed: _entrando ? null : _entrar,
                      child: _entrando
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              'Entrar',
                              style: GoogleFonts.dmSans(
                                fontSize: 16,
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _entrando ? null : _abrirRecuperacaoSenha,
                    child: const Text('Esqueci minha senha'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label) {
    return InputDecoration(labelText: label);
  }
}

class PontoPage extends StatefulWidget {
  const PontoPage({
    super.key,
    required this.nome,
    required this.codigo,
    required this.onLogout,
  });

  final String nome;
  final String codigo;
  final Future<void> Function() onLogout;

  @override
  State<PontoPage> createState() => _PontoPageState();
}

class _PontoPageState extends State<PontoPage> with WidgetsBindingObserver {
  bool _estaDentro = false;
  bool _carregando = false;
  DateTime? _ultimoTimestamp;
  String? _ultimoTipo;
  String? _ultimaData;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prepararEscalas();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_carregando) _prepararEscalas();
  }

  /// Gera os pontos automáticos provisórios das escalas que já passaram e recarrega o estado.
  Future<void> _prepararEscalas() async {
    try {
      await aplicarEscalasPendentes(nome: widget.nome, matricula: widget.codigo);
    } catch (_) {
      // sem rede ou sem escala: segue com o ponto normal
    }
    if (mounted) await _carregarUltimoPonto();
  }

  Future<void> _carregarUltimoPonto() async {
    try {
      // Só `where` em um campo: não exige índice composto. Ordenação no cliente.
      final snapshot = await FirebaseFirestore.instance
          .collection('pontos')
          .where('matricula', isEqualTo: widget.codigo)
          .get()
          .timeout(_firestoreTimeout);

      if (!mounted) return;
      if (snapshot.docs.isEmpty) {
        setState(() {});
        return;
      }

      QueryDocumentSnapshot<Map<String, dynamic>>? latestDoc;
      DateTime? latestDt;
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final ts = data['timestamp'];
        final dt = ts is Timestamp ? ts.toDate() : null;
        if (dt == null) continue;
        if (latestDt == null || dt.isAfter(latestDt)) {
          latestDt = dt;
          latestDoc = doc;
        }
      }
      if (latestDoc == null) {
        setState(() {});
        return;
      }

      final data = latestDoc.data();
      final ts = data['timestamp'];
      final tipo = data['tipo'] as String?;
      final dataStr = data['data'] as String?;
      final dt = ts is Timestamp ? ts.toDate() : null;

      setState(() {
        _ultimoTimestamp = dt;
        _ultimoTipo = tipo;
        _ultimaData = dataStr;
        _estaDentro = tipo == 'ENTRAR';
      });
    } catch (e) {
      if (!mounted) return;
      _showMessage('Falha ao carregar último ponto: $e', Paleta.aviso);
    }
  }

  Future<void> _aoTocarBotao() async {
    if (!_estaDentro) {
      await _registrar('ENTRAR');
      return;
    }
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sair?'),
        content: const Text('Tem certeza que deseja sair?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Não')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Sim, sair')),
        ],
      ),
    );
    if (confirmou == true && mounted) await _registrar('SAIR');
  }

  Future<void> _registrar(String tipo) async {
    final agora = DateTime.now();

    final dataStr =
        '${agora.day.toString().padLeft(2, '0')}/${agora.month.toString().padLeft(2, '0')}/${agora.year}';
    final horaStr =
        '${agora.hour.toString().padLeft(2, '0')}:${agora.minute.toString().padLeft(2, '0')}:${agora.second.toString().padLeft(2, '0')}';

    operacoesCriticasEmAndamento++;
    setState(() {
      _carregando = true;
      _estaDentro = !_estaDentro;
    });

    try {
      await (() async {
        await _savePonto(
          tipo: tipo,
          data: dataStr,
          hora: horaStr,
          timestamp: agora,
        );
      })().timeout(_registroTimeout);

      if (!mounted) return;
      setState(() {
        _ultimoTipo = tipo;
        _ultimaData = dataStr;
        _ultimoTimestamp = agora;
      });
      _showMessage('$tipo registrado às $horaStr', Paleta.sucesso);
    } on TimeoutException {
      if (!mounted) return;
      setState(() => _estaDentro = !_estaDentro);
      _showMessage(
        'Tempo excedido ao salvar no Firebase. Verifique regras/index/rede.',
        Paleta.alerta,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _estaDentro = !_estaDentro);
      _showMessage('Erro ao registrar: $e', Paleta.alerta);
    } finally {
      operacoesCriticasEmAndamento--;
      if (mounted) {
        setState(() => _carregando = false);
      }
    }
  }

  Future<void> _savePonto({
    required String tipo,
    required String data,
    required String hora,
    required DateTime timestamp,
  }) async {
    if (kDemo) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return; // modo de teste: nada é gravado
    }
    await FirebaseFirestore.instance.collection('pontos').add({
      'nome': widget.nome,
      'matricula': widget.codigo,
      'tipo': tipo,
      'data': data,
      'hora': hora,
      'timestamp': Timestamp.fromDate(timestamp),
      'createdAt': FieldValue.serverTimestamp(),
    }).timeout(_firestoreTimeout);
  }

  Future<void> _abrirRegistroEsquecido() async {
    final salvos = await mostrarRegistroRetroativo(
      context,
      nome: widget.nome,
      matricula: widget.codigo,
    );
    if (salvos == null || salvos.isEmpty || !mounted) return;
    await _carregarUltimoPonto();
    if (!mounted) return;
    _showMessage(
      kDemo ? 'Modo teste: nada foi gravado.' : 'Registro salvo (${salvos.join(' e ')}).',
      Paleta.sucesso,
    );
  }

  void _showMessage(String text, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), backgroundColor: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSair = _estaDentro;

    return Scaffold(
      backgroundColor: _kBackground,
      appBar: AppBar(
        title: const Text('Registro de Ponto'),
        leading: IconButton(
          icon: const Icon(Icons.calendar_month_outlined),
          tooltip: 'Escala',
          onPressed: _carregando
              ? null
              : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EscalaPage(nome: widget.nome, matricula: widget.codigo),
                    ),
                  ),
        ),
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            onPressed: _carregando ? null : widget.onLogout,
            icon: const Icon(Icons.logout),
            tooltip: 'Sair',
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Column(
          children: [
            const Spacer(flex: 2),
            const SizedBox(height: 24),
            Center(
              child: GestureDetector(
                onTap: _carregando ? null : _aoTocarBotao,
                child: Container(
                  width: 210,
                  height: 210,
                  padding: EdgeInsets.all(isSair && !_carregando ? 7 : 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSair && !_carregando ? Paleta.ativo : Paleta.linha,
                  ),
                  child: Container(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                    ),
                    alignment: Alignment.center,
                    child: _carregando
                        ? const SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Paleta.tinta,
                            ),
                          )
                        : Text(
                            isSair ? 'Sair' : 'Entrar',
                            style: GoogleFonts.dmSans(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: Paleta.tinta,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            const Spacer(flex: 1),
            const SizedBox(height: 40),
            PontosNaoConfirmados(matricula: widget.codigo, onAlterou: _carregarUltimoPonto),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _carregando ? null : _abrirRegistroEsquecido,
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: const Text('Editar ponto'),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _carregando ? null : () => gerarPlanilhaMensal(context),
                  icon: const Icon(Icons.table_view),
                  label: const Text('Gerar planilha completa'),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
              child: Column(
                children: [
                  Text(
                    widget.nome,
                    style: GoogleFonts.dmSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: _kGrayText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.codigo,
                    style: GoogleFonts.dmSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: _kGrayText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({
    super.key,
    required this.onSenhaAtualizada,
    required this.onLogout,
  });

  final Future<void> Function() onSenhaAtualizada;
  final Future<void> Function() onLogout;

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _novaSenhaController = TextEditingController();
  final _confirmarSenhaController = TextEditingController();
  bool _salvando = false;

  @override
  void dispose() {
    _novaSenhaController.dispose();
    _confirmarSenhaController.dispose();
    super.dispose();
  }

  Future<void> _salvarNovaSenha() async {
    if (_salvando) return;
    final novaSenha = _novaSenhaController.text;
    final confirmar = _confirmarSenhaController.text;

    if (novaSenha.length < 6) {
      _showMessage('A nova senha deve ter no mínimo 6 caracteres.', Paleta.aviso);
      return;
    }
    if (novaSenha != confirmar) {
      _showMessage('As senhas não conferem.', Paleta.aviso);
      return;
    }
    if (novaSenha == _senhaInicialFuncionario || novaSenha == _senhaInicialAdmin) {
      _showMessage('Escolha uma senha diferente da senha inicial.', Paleta.aviso);
      return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _showMessage('Sessão inválida. Faça login novamente.', Paleta.alerta);
      await widget.onLogout();
      return;
    }

    setState(() => _salvando = true);
    try {
      await user.updatePassword(novaSenha).timeout(_authTimeout);
      final email = (user.email ?? '').toLowerCase();
      if (email.isNotEmpty) {
        await FirebaseFirestore.instance
            .collection(_kColecaoSegurancaUsuarios)
            .doc(email)
            .set({
              'senhaInicialBloqueada': true,
              'updatedAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true))
            .timeout(_firestoreTimeout);
      }
      await widget.onSenhaAtualizada();
      if (!mounted) return;
      _showMessage('Senha atualizada com sucesso.', Paleta.sucesso);
    } on FirebaseAuthException catch (e) {
      _showMessage('Falha ao atualizar senha: ${e.message ?? e.code}', Paleta.alerta);
    } on TimeoutException {
      _showMessage('Tempo excedido ao atualizar senha.', Paleta.alerta);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  void _showMessage(String text, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), backgroundColor: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBackground,
      appBar: AppBar(
        title: const Text('Troca de senha obrigatória'),
        actions: [
          IconButton(
            onPressed: _salvando ? null : widget.onLogout,
            icon: const Icon(Icons.logout),
            tooltip: 'Sair',
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'No primeiro acesso, troque a senha padrão para continuar.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(color: _kGrayText),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _novaSenhaController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Nova senha'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirmarSenhaController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Confirmar nova senha'),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _salvando ? null : _salvarNovaSenha,
                    child: _salvando
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Salvar nova senha'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
