# Ponto — app de registro de ponto eletrônico

App Flutter (foco: **web/PWA**) em que o funcionário faz login com nome + matrícula + senha e bate o ponto
(ENTRAR/SAIR) com um botão circular. O administrador vê os pontos de todos e exporta a planilha mensal (.xlsx).
Backend: **Firebase** (Auth + Firestore + Hosting), projeto `ponto-444b1`.

Idioma: tudo em português (Brasil) — UI, mensagens de commit, comentários e respostas.

**O app está em produção com usuários reais.** Todo push no `main` vai ao ar em minutos (ver Deploy).
Nunca dar push, deploy ou mudar `firestore.rules` sem o OK explícito do usuário nesta conversa.

`AGENTS.md` e `.cursor/` são a configuração do Cursor (ainda usada por outros colaboradores): manter em sincronia
com este arquivo quando uma regra mudar.

## Onde está cada coisa

| Caminho | O que é |
|---|---|
| `lib/main.dart` | **O app inteiro** (~2.200 linhas, um arquivo só): tema, sessão, login, ponto, admin, troca de senha. |
| `lib/firebase_options.dart` | Config do FlutterFire. Só **web** está preenchido; android/ios/macos têm placeholders `COLE_*_APP_ID`. |
| `lib/force_reload_{stub,web}.dart` | Import condicional: botão "Atualizar" faz `location.reload()` no web, no-op nas outras plataformas. |
| `firestore.rules` / `firestore.indexes.json` | Regras (hoje **abertas**, ver Pendências) e índice `pontos(matricula ASC, timestamp DESC)`. |
| `firebase.json`, `.firebaserc` | Hosting serve `build/web` com rewrite SPA para `/index.html`. |
| `scripts/set-admin-claim.mjs` | `npm run admin:set-claim -- <email>`: aplica custom claim `admin=true` (lê `FIREBASE_KEY` em base64). **O app não usa esse claim.** |
| `scripts/serve-build-web.ps1` | Servidor estático PowerShell para `build/web` (porta 5173, fallback SPA). |
| `Code.gs` + `orientacoes.txt` | **Legado**: especificação original e Apps Script que gravava no Google Sheets. O app atual não chama mais o Sheets. |
| `.github/workflows/deploy-pages.yml` | Push no `main` → build web → GitHub Pages (`--base-href=/ponto/`). **Funciona.** |
| `.github/workflows/deploy.yml` | Pages + Firebase Hosting. **Inválido** (usa `secrets` no `if:` do job) — falha em todo push. |
| `.github/workflows/repo-layout.yml` + `scripts/check-repo-layout.sh` | Guardrail: um único `pubspec.yaml`, na raiz; workflows só na raiz. |
| `functions/index.js` | Cloud Function `resetPasswordByMatricula` (us-central1). Exige plano Blaze; **o app atual não a chama**. |
| `docs/pipeline/` | Modelo genérico de pipeline de IA (Kenlo) com tarefas de outros produtos; não é documentação do Ponto. |
| `test/widget_test.dart` | Um teste de widget, **desatualizado/quebrado**. |

## Fluxo do app (`lib/main.dart`)

- `AppShell` lê a sessão de `SharedPreferences` (`ponto_logado`, `ponto_nome`, `ponto_codigo`, `ponto_admin`,
  `ponto_troca_senha`) e decide a tela: `LoginPage` → `AdminPage` | `ChangePasswordPage` | `PontoPage`.
- **Login**: a matrícula vira um e-mail sintético `<matricula>@ponto.app` no Firebase Auth.
  - Senha terminada em `admin` ⇒ perfil admin (decidido **no cliente**).
  - Primeiro acesso com a senha inicial (`_senhaInicialFuncionario` / `_senhaInicialAdmin`, constantes no código)
    cria a conta automaticamente e força a troca de senha (`ChangePasswordPage`, grava `seguranca_usuarios/<email>`).
  - "Esqueci minha senha" usa `sendPasswordResetEmail` para o e-mail sintético (que não recebe e-mail).
- **PontoPage**: carrega o último ponto da matrícula (filtra só por `matricula`, ordena no cliente para não
  exigir índice), alterna ENTRAR/SAIR, bloqueia novo registro em menos de 10 min (`_minutosEntreRegistros`),
  grava em `pontos`. "Ajustar horário" edita/cria direto o registro do dia (`origem: 'ajuste_funcionario'`), sem aprovação.
- **AdminPage**: stream de `pontos` (limit 1200), tabela agregada por profissional, detalhe por dia
  (primeira entrada / última saída), botão "Gerar planilha completa" → escolhe mês → `.xlsx` via `excel` + `share_plus`.
  Atalho "Bater meu ponto" abre `PontoPage(apenasVolta: true)`.

### Modelo de dados (Firestore)

- `pontos/{auto}`: `nome`, `matricula`, `tipo` (`ENTRAR`|`SAIR`), `data` (`dd/MM/yyyy`), `hora` (`HH:mm:ss`),
  `timestamp` (Timestamp — fonte de verdade para ordenar/filtrar), `createdAt`, opcional `updatedAt`, `origem`.
- `solicitacoes_correcao/{id}`: `matricula`, `nome`, `tipoSolicitado`, `dataSolicitada`, `horaSolicitada`,
  `justificativa`, `status` (`pendente`|`aprovada`|`rejeitada`), `decisaoPor`, `decisaoEm`, `motivoRejeicao`, `pontoAplicadoId`.
- `seguranca_usuarios/{email}`: `senhaInicialBloqueada`, `updatedAt`.
- `fechamentos`: reservada, sem uso.

Datas e horas são strings pt-BR; ao comparar, use `timestamp`. Mantenha `data`/`hora` no mesmo formato ao gravar.

## Comandos

O Flutter **não está no PATH**. Use o SDK local 3.41.9 (o CI usa 3.41.1; `pubspec` exige Dart `^3.8.0`):

```powershell
$flutter = "C:\Repo\.flutter_sdk\extract_3419\flutter\bin\flutter.bat"
& $flutter pub get
& $flutter analyze
& $flutter test
& $flutter build web --release
& $flutter run -d web-server --web-port 5173 --web-hostname 127.0.0.1
```

(No Git Bash: `/c/Repo/.flutter_sdk/extract_3419/flutter/bin/flutter`.) O SDK em `.flutter_sdk/extract/` é 3.29.3 e **não**
compila este projeto. `run_web.sh` e as menções a `fvm` vêm do setup antigo (macOS/Cursor).

Preview no painel do Claude: configuração `ponto-web` em `.claude/launch.json`.

## Deploy (produção)

**Produção = `https://gsbarbosa.github.io/ponto/`** (confirmado pelo usuário: é o endereço que os usuários usam).
O Firebase Hosting abaixo existe, mas não é usado pelos usuários: ignorar, a menos que o usuário peça.
Firebase continua sendo o backend (Auth + Firestore). Há duas URLs no ar, servindo o mesmo build:

| URL | Como atualiza |
|---|---|
| `https://gsbarbosa.github.io/ponto/` | **Automático**: push no `main` → workflow "Deploy to GitHub Pages" (~3–5 min). |
| `https://ponto-444b1.web.app` (e `.firebaseapp.com`) | **Manual** hoje (`deploy.yml` está quebrado): `firebase deploy` local. |

Deploy manual do Firebase (sempre com confirmação do usuário):

```powershell
& $flutter build web --release
firebase deploy --only hosting --project ponto-444b1
# regras/índices só quando mudarem: --only firestore:rules,firestore:indexes
```

O Firebase CLI não está no PATH (`npx firebase-tools` funciona com Node); exige `firebase login` feito **pelo usuário**.
Mudança em `firestore.rules` vale na hora para todos — nunca enviar sem revisar com o usuário.
Usuários com o PWA aberto só pegam a versão nova após recarregar (botão "Atualizar" do app).

Antes de cada push no `main`: `flutter analyze` sem erros novos + `flutter build web --release` passando
+ `bash scripts/check-repo-layout.sh`. Testar no preview local (`ponto-web`) quando mexer em tela.

## Atualização automática do app (PWA instalado no celular)

Quem instalou o app pela tela inicial do celular não tem botão de recarregar do navegador, então o app se atualiza sozinho:

- Todo deploy grava `build-id.txt` (sha do commit) em `build/web` **e** compila o app com `--dart-define=BUILD_ID=<sha>`
  (workflow `deploy-pages.yml`). Em desenvolvimento `BUILD_ID` é `dev` e a checagem fica desligada.
- `lib/app_update.dart` compara o `BUILD_ID` embutido com o `build-id.txt` do servidor (sem cache). `AppShell` checa ao abrir o app,
  ao voltar do segundo plano (atualiza sozinho) e a cada 10 min com o app aberto (só mostra o aviso "ATUALIZAR").
- `forceReload()` (`lib/force_reload_web.dart`) remove service workers/caches, rebaixa `main.dart.js`, `flutter_bootstrap.js` etc. com
  `cache: 'reload'` (o GitHub Pages manda `max-age=600`) e só então recarrega. O botão "Atualizar" da barra usa a mesma função.
- Freio anti-loop: para o mesmo build remoto, só 1 atualização automática a cada 10 min (`autorizarAtualizacaoAutomatica`).
- **Não remover** o passo "Gravar build-id" nem o `--dart-define` do workflow: sem eles a atualização automática para de funcionar (silenciosamente).
- Para testar localmente: `flutter build web --release --dart-define=BUILD_ID=antiga`, criar `build/web/build-id.txt` com outro valor e servir
  `build/web` (`ponto-web`); o app deve recarregar 1 vez e depois mostrar o aviso.

## Modo de teste (preview) e protótipos visuais

- `lib/demo.dart`: `kDemo` só é verdadeiro com `--dart-define=DEMO=true`. Nesse modo aparece uma barra marrom no topo
  (**Administrador / Funcionário / Login**) que abre essas telas sem login, **nada é gravado** no Firestore (só leitura)
  e os protótipos aparecem. O deploy **não** passa essa flag, então em produção nada disso existe (verificado no JS gerado).
- Protótipos só visuais, com dados de exemplo (`lib/escala_visual.dart`): pergunta da véspera "Você trabalha amanhã?" + horário
  de chegada, previsão de saída e painel do administrador "Escala de amanhã". As respostas ficam só na memória.
  Falta fazer (depende de Firebase/plano Blaze): perguntas diárias por notificação, lembretes no horário e leitura da
  planilha de escala (abas por mês, blocos semanais domingo–sábado, uma linha por técnico: Aminas, Ana, Andrey, Ângelo,
  Fernando, Isaías, Luiz; célula "09h - 18h" = escalado; vazio/Folga = sem escala; Férias; "escalado" = escalado sem horário definido).
- **Esqueci de bater o ponto** (`lib/registro_retroativo.dart`, funcional): o funcionário escolhe um dia passado (até 90 dias) e informa
  entrada e/ou saída; grava em `pontos` com `origem: 'registro_retroativo'` (entra na planilha mensal do admin). Se já existir
  marcação do mesmo tipo no dia, pede confirmação para substituir. O app agora usa locale pt-BR (`flutter_localizations`).
- Preview de teste: `flutter build web --release --dart-define=DEMO=true` e servir `build/web` (`ponto-web`). Nunca publicar build com DEMO.

## Repositório

- Clone em `C:\Repo\ponto` de `github.com/gsbarbosa/ponto`, branch `main` (padrão e de produção).
  Autor local: `dreyhenriqueart`; colaborador: Gustavo Barbosa (que usa o Cursor). Fazer `git fetch` / `git pull`
  antes de começar, para não sobrescrever trabalho dele.
- `C:\Repo` é um outro repositório (monorepo local, branch `developer`) que contém uma **cópia antiga** em
  `C:\Repo\ponto_app` — não editar lá; ela não gera deploy.
- Regra herdada do Cursor: **um único projeto Flutter, na raiz**. Não rodar `flutter create`, não criar outro
  `pubspec.yaml`, não criar `ponto_app/`. Workflows só em `.github/workflows/`. Documentação extra em `docs/`.

## Convenções

- Commits pequenos, um tema por commit, mensagens em pt-BR no padrão `feat|fix|refactor|chore(escopo): …`.
- Antes de commit/PR: `flutter analyze` (e `flutter build web --release` se mexer em build/deploy). Ver a skill `/ponto-git-workflow`.
- PR para `main` descrevendo o quê/por quê e se muda Hosting ou regras do Firestore.
- Mantenha o padrão do código: timeouts explícitos (`_firestoreTimeout`, `_authTimeout`, `_registroTimeout`),
  checagem de `mounted` após `await`, mensagens ao usuário via `SnackBar` (`_showMessage`), fonte `GoogleFonts.dmSans`,
  tema escuro com as constantes `_k*` do topo de `main.dart`.
- Nunca commitar chaves de service account (`*-firebase-adminsdk-*.json`, `FIREBASE_KEY`). `firebase_options.dart` é público por natureza.

## Pendências e riscos conhecidos

- **Segurança**: `firestore.rules` libera leitura/escrita para qualquer um; o perfil admin é decidido no cliente
  (senha termina em `admin`); as senhas iniciais estão no código-fonte, e quem as conhece cria conta (até admin) para
  qualquer matrícula nova. O caminho previsto é usar o custom claim `admin` (`scripts/set-admin-claim.mjs`) nas regras.
- "Esqueci minha senha" não funciona de fato (e-mail `@ponto.app` não existe). No `main` existe a Cloud Function
  `resetPasswordByMatricula`, mas o `main.dart` atual não a chama (o merge de 2026-06-05 manteve a versão sem ela).
- Código morto no `AdminPage` (aviso do analyzer): solicitações de correção (aprovar/rejeitar), filtros, export CSV, KPI.
- `flutter analyze`: 18 avisos (código morto, `dart:html` obsoleto → migrar para `package:web`, `DropdownButtonFormField.value` obsoleto).
- `flutter test` falha: o teste procura textos antigos ("Entrar", "Código de matrícula") e não inicializa o Firebase.
- Regras da especificação original ainda não implementadas: saída automática "Não informado" quando o dia vira sem SAIR;
  botão premium "Solicitar ajuste" (foi substituído por "Ajustar horário" livre).
- `deploy.yml`: `secrets` não pode ser usado em `if:` de job; o job `deploy_firebase` é inválido como está.
