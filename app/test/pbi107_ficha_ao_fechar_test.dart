import 'package:dio/dio.dart';
import 'package:diario_treino/core/localizacao/material_pt.dart';
import 'package:diario_treino/features/catalogo/catalogo_repository.dart';
import 'package:diario_treino/features/catalogo/metrica.dart';
import 'package:diario_treino/features/fichas/editar_alvos_screen.dart';
import 'package:diario_treino/features/fichas/fichas_repository.dart';
import 'package:diario_treino/features/fichas/fichas_screen.dart';
import 'package:diario_treino/features/fichas/plano_models.dart';
import 'package:diario_treino/features/sessao/sessao_repository.dart';
import 'package:diario_treino/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// PBI-107 (reabre a PBI-100): ao fechar a tela de alvos, a ficha por baixo já
/// tem o valor novo no PRIMEIRO frame, sem esperar a rede. O teste da PBI-100
/// conferia depois do `pumpAndSettle`, que espera a releitura terminar.

const _metricas = <Metrica>[
  Metrica(id: 1, codigo: 'CARGA_KG', nome: 'Carga', unidade: 'kg', eixo: 'INTENSIDADE'),
  Metrica(id: 10, codigo: 'REPETICOES', nome: 'Repetições', unidade: 'rep', eixo: 'VOLUME'),
];

const _alvo = AlvoExercicio(
  intensidadeMetricaId: 1,
  intensidadeMetricaCodigo: 'CARGA_KG',
  intensidadeMetricaNome: 'Carga',
  intensidadeAlvo: null,
  volumeMetricaId: 10,
  volumeMetricaCodigo: 'REPETICOES',
  volumeMetricaNome: 'Repetições',
  volumeAlvo: null,
);

/// "Servidor" em memória com rede lenta: a ficha f1 com um exercício.
class _RepoFichas extends FichasRepository {
  _RepoFichas() : super(Dio());

  int rodadas = 1;
  int leiturasFicha = 0;
  Duration atraso = const Duration(milliseconds: 300);

  /// Depois do PUT, as leituras da ficha falham (rede caiu).
  bool falharLeituraDepoisDoSalvar = false;
  bool _salvou = false;

  TreinoDetalhe _ficha() => TreinoDetalhe(
        id: 'f1',
        nome: 'A',
        descricao: null,
        ordem: 1,
        exercicios: [
          TreinoExercicioResumo(
            id: 'te1',
            exercicioId: 'e1',
            nome: 'Supino reto',
            grupoMuscular: 'peito',
            modalidade: 'FORCA',
            ordem: 1,
            rodadas: rodadas,
            descansoSeg: null,
            instrucao: null,
            alvo: _alvo,
          ),
        ],
      );

  @override
  Future<TreinoDetalhe> obterFicha(String treinoId) async {
    leiturasFicha++;
    final resposta = _ficha();
    final falhar = falharLeituraDepoisDoSalvar && _salvou;
    await Future<void>.delayed(atraso);
    if (falhar) throw const FichasException('Sem conexão.');
    return resposta;
  }

  @override
  Future<void> definirAlvos({
    required String treinoId,
    required String treinoExercicioId,
    required int series,
    required int intensidadeMetricaId,
    double? intensidadeAlvo,
    required int volumeMetricaId,
    double? volumeAlvo,
    double? volumeAlvoMax,
    int? descansoSeg,
    String? instrucao,
    List<MarcadorRodada> marcadores = const [],
  }) async {
    await Future<void>.delayed(atraso);
    rodadas = series;
    _salvou = true;
  }
}

/// Avisa quando a tela de alvos sai da pilha.
class _Observador extends NavigatorObserver {
  bool alvosFechou = false;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == null && route is MaterialPageRoute) {
      alvosFechou = true;
    }
  }
}

Widget _app(_RepoFichas repo, _Observador obs) => ProviderScope(
      overrides: [
        fichasRepositoryProvider.overrideWithValue(repo),
        planoAtivoProvider.overrideWith((ref) async => const PlanoAtivo(
              id: 'p1',
              nome: 'Hipertrofia',
              treinos: [TreinoResumo(id: 'f1', nome: 'A', descricao: null, ordem: 1)],
            )),
        fichaTemSessoesProvider.overrideWith((ref, id) async => false),
        sessoesRecentesProvider.overrideWith((ref) async => []),
        metricasProvider.overrideWith((ref) async => _metricas),
      ],
      child: MaterialApp(
        theme: AppTheme.claro,
        localizationsDelegates: LocalizacoesPt.delegates,
        navigatorObservers: [obs],
        home: const FichasScreen(fichaInicialId: 'f1'),
      ),
    );

/// Texto do cartão na ficha (fora da tela de alvos, cujo resumo também diz
/// "N séries").
Finder _naFicha(String texto) => find.descendant(
    of: find.byType(FichasScreen), matching: find.textContaining(texto));

Future<void> _abrirApp(WidgetTester tester, _RepoFichas repo, _Observador obs) async {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(repo, obs));
  await tester.pumpAndSettle();
}

/// Abre os alvos do exercício e ajusta as séries até [alvo].
Future<void> _ajustarSeries(WidgetTester tester, {required int de, required int para}) async {
  await tester.tap(find.text('Supino reto'));
  await tester.pumpAndSettle();
  expect(find.byType(EditarAlvosScreen), findsOneWidget);
  final rotulo = para > de ? 'Mais uma série' : 'Menos uma série';
  for (var i = 0; i < (para - de).abs(); i++) {
    await tester.tap(find.bySemanticsLabel(rotulo));
    await tester.pump();
  }
}

/// Toca em SALVAR e anda frame a frame até a tela de alvos sair da pilha.
/// Devolve quando o primeiro frame depois do `pop` foi desenhado.
Future<void> _salvarAteFechar(WidgetTester tester, _Observador obs) async {
  obs.alvosFechou = false;
  await tester.tap(find.text('SALVAR'));
  for (var i = 0; i < 200 && !obs.alvosFechou; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(obs.alvosFechou, isTrue, reason: 'a tela de alvos não fechou');
  await tester.pump(); // primeiro frame depois do pop
}

void main() {
  testWidgets('1 → 4 → 5 séries: o primeiro frame depois de fechar já mostra o valor novo',
      (tester) async {
    final repo = _RepoFichas();
    final obs = _Observador();
    await _abrirApp(tester, repo, obs);
    expect(_naFicha('1 série'), findsOneWidget);
    // O botão tracejado da ficha aciona também pela semântica.
    expect(tester.getSemantics(find.bySemanticsLabel('Adicionar exercício à ficha')),
        containsSemantics(isButton: true, hasTapAction: true));

    await _ajustarSeries(tester, de: 1, para: 4);
    await _salvarAteFechar(tester, obs);
    expect(repo.rodadas, 4);
    expect(_naFicha('4 séries'), findsOneWidget);
    expect(_naFicha('1 série'), findsNothing);
    await tester.pumpAndSettle();
    expect(_naFicha('4 séries'), findsOneWidget);

    await _ajustarSeries(tester, de: 4, para: 5);
    await _salvarAteFechar(tester, obs);
    expect(repo.rodadas, 5);
    expect(_naFicha('5 séries'), findsOneWidget);
    expect(_naFicha('4 séries'), findsNothing);
    await tester.pumpAndSettle();
    expect(_naFicha('5 séries'), findsOneWidget);
  });

  testWidgets('enquanto espera a ficha recarregar, SALVAR mostra o progresso e não aceita outro toque',
      (tester) async {
    final repo = _RepoFichas();
    final obs = _Observador();
    await _abrirApp(tester, repo, obs);
    await _ajustarSeries(tester, de: 1, para: 2);

    await tester.tap(find.text('SALVAR'));
    // Passou o PUT (300 ms), ainda relendo a ficha.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(EditarAlvosScreen), findsOneWidget);
    expect(find.text('SALVAR'), findsNothing);
    final botao = tester.widget<FilledButton>(find.ancestor(
        of: find.byType(CircularProgressIndicator), matching: find.byType(FilledButton)));
    expect(botao.onPressed, isNull);
    await tester.pumpAndSettle();
    expect(find.byType(EditarAlvosScreen), findsNothing);
    expect(_naFicha('2 séries'), findsOneWidget);
  });

  testWidgets('se a releitura falhar, a tela de alvos fecha e a ficha mostra "Tentar de novo"',
      (tester) async {
    final repo = _RepoFichas()..falharLeituraDepoisDoSalvar = true;
    final obs = _Observador();
    await _abrirApp(tester, repo, obs);
    await _ajustarSeries(tester, de: 1, para: 3);

    await tester.tap(find.text('SALVAR'));
    // Sem pumpAndSettle: o Riverpod re-tenta a leitura que falhou sozinho.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(repo.rodadas, 3); // a gravação aconteceu
    expect(find.byType(EditarAlvosScreen), findsNothing);
    expect(find.text('Tentar de novo'), findsOneWidget);

    // A rede volta: "Tentar de novo" traz o valor gravado.
    repo.falharLeituraDepoisDoSalvar = false;
    await tester.tap(find.text('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(_naFicha('3 séries'), findsOneWidget);
  });
}
