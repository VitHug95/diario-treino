import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rede/cliente_http.dart';
import '../auth/perfil_api.dart';
import '../fichas/fichas_repository.dart';
import '../fichas/plano_models.dart';
import '../progresso/progresso_models.dart';
import '../sessao/sessao_models.dart';
import 'cref_models.dart';
import 'educador_models.dart';

/// Erro de negócio do modo educador (vínculo/convite), com mensagem amigável.
class EducadorException implements Exception {
  const EducadorException(this.mensagem);
  final String mensagem;

  @override
  String toString() => mensagem;
}

/// Acesso aos endpoints de vínculo educador-aluno (PBI-85/88) via API.
class EducadorRepository {
  EducadorRepository(this._dio);

  final Dio _dio;

  /// Ativa o modo educador: concede o papel EDUCADOR ao usuário logado
  /// (idempotente). Devolve o perfil atualizado com os papéis.
  Future<Perfil> ativarEducador() async {
    try {
      final resposta = await _dio.post<Map<String, dynamic>>('/me/papeis/educador');
      return Perfil.doJson(resposta.data!);
    } on DioException catch (e) {
      throw EducadorException(_traduzir(e));
    }
  }

  /// Convida um aluno por e-mail (cria o vínculo pendente).
  Future<void> convidar(String email) => _executar(
        () => _dio.post<void>('/vinculos', data: {'email': email}),
        traduzir: _traduzirConvite,
      );

  /// Convites pendentes em que o usuário logado é o aluno.
  Future<List<ConvitePendente>> listarConvitesPendentes() async {
    final resposta = await _dio.get<List<dynamic>>('/vinculos/pendentes');
    return (resposta.data ?? [])
        .cast<Map<String, dynamic>>()
        .map(ConvitePendente.doJson)
        .toList();
  }

  /// O aluno aceita o convite (vira vínculo ativo + registra o consentimento).
  Future<void> aceitar(String vinculoId) =>
      _executar(() => _dio.post<void>('/vinculos/$vinculoId/aceitar'));

  /// O aluno recusa o convite.
  Future<void> recusar(String vinculoId) =>
      _executar(() => _dio.post<void>('/vinculos/$vinculoId/recusar'));

  /// Encerra um vínculo ativo (educador ou aluno).
  Future<void> encerrar(String vinculoId) => _executar(
        () => _dio.post<void>('/vinculos/$vinculoId/encerrar'),
        traduzir: _traduzirEncerrar,
      );

  // ---- Habilitação pelo CREF (PBI-106) ----

  /// Se a verificação é exigida e o registro do usuário logado.
  Future<SituacaoCref> obterSituacaoCref() async {
    final resposta = await _dio.get<Map<String, dynamic>>('/me/educador/cref');
    return SituacaoCref.doJson(resposta.data!);
  }

  /// Consulta o CREF. O CPF vai só no corpo (nunca na URL) e não é guardado.
  Future<ResultadoVerificacaoCref> verificarCref({
    required String uf,
    required String numero,
    required String cpf,
  }) async {
    try {
      final resposta = await _dio.post<Map<String, dynamic>>(
        '/me/educador/cref/verificar',
        // Só chega aqui com "Eu permito" marcado na tela (PBI-106).
        data: {'uf': uf, 'numero': numero, 'cpf': cpf, 'permiteConsulta': true},
      );
      return ResultadoVerificacaoCref.doJson(resposta.data!);
    } on DioException catch (e) {
      throw EducadorException(switch (e.response?.statusCode) {
        400 => 'Confira a UF, o número e o CPF.',
        409 => 'Este registro do CREF já está ligado a outra conta.',
        429 => 'Você já tentou 5 vezes hoje. Tente amanhã.',
        null => 'Sem conexão. Verifique sua internet e tente de novo.',
        _ => 'Não foi possível verificar agora. Tente de novo.',
      });
    }
  }

  /// Envia UF, número e foto da carteira (PBI-106, 27/11). Só chega aqui com
  /// "Eu permito" marcado na tela.
  Future<ResultadoVerificacaoCref> declararCref({
    required String uf,
    required String numero,
    required Uint8List foto,
    required String tipoFoto,
  }) async {
    try {
      final resposta = await _dio.post<Map<String, dynamic>>(
        '/me/educador/cref/declarar',
        data: FormData.fromMap({
          'uf': uf,
          'numero': numero,
          'permiteUso': 'true',
          'foto': MultipartFile.fromBytes(
            foto,
            filename: tipoFoto == 'image/png' ? 'carteira.png' : 'carteira.jpg',
            contentType: DioMediaType.parse(tipoFoto),
          ),
        }),
      );
      return ResultadoVerificacaoCref.doJson(resposta.data!);
    } on DioException catch (e) {
      throw EducadorException(switch (e.response?.statusCode) {
        400 => _erroDaFoto(e) ?? 'Confira a UF, o número e a foto.',
        409 => 'Este registro do CREF já está ligado a outra conta.',
        null => 'Sem conexão. Verifique sua internet e tente de novo.',
        _ => 'Não foi possível enviar agora. Tente de novo.',
      });
    }
  }

  static String? _erroDaFoto(DioException e) {
    final dados = e.response?.data;
    if (dados is! Map) return null;
    final erros = dados['errors'];
    final foto = erros is Map ? erros['foto'] : null;
    return foto is List && foto.isNotEmpty ? foto.first.toString() : null;
  }

  /// Educadores com vínculo ativo do aluno logado (PBI-104).
  Future<List<EducadorVinculado>> listarEducadores() async {
    final resposta = await _dio.get<List<dynamic>>('/educadores');
    return (resposta.data ?? [])
        .cast<Map<String, dynamic>>()
        .map(EducadorVinculado.doJson)
        .toList();
  }

  /// Alunos com vínculo ativo do educador logado.
  Future<List<AlunoVinculado>> listarAlunos() async {
    final resposta = await _dio.get<List<dynamic>>('/alunos');
    return (resposta.data ?? [])
        .cast<Map<String, dynamic>>()
        .map(AlunoVinculado.doJson)
        .toList();
  }

  // ---- Dados do aluno (PBI-88c): leitura via ?atletaId= (regra 11.3 no back).
  // Reusa os endpoints da PBI-86. O educador só enxerga quem tem vínculo ativo
  // (senão a API responde 404). Observação privada do aluno já vem oculta.

  /// Exercícios que o aluno já treinou (seletor do gráfico de evolução).
  Future<List<ExercicioComHistorico>> exerciciosDoAluno(String atletaId) async {
    final resposta = await _dio.get<List<dynamic>>(
      '/progresso/exercicios',
      queryParameters: {'atletaId': atletaId},
    );
    return (resposta.data ?? [])
        .cast<Map<String, dynamic>>()
        .map(ExercicioComHistorico.doJson)
        .toList();
  }

  /// Evolução de um exercício do aluno no período.
  Future<ProgressoExercicio> progressoDoAluno(
    String atletaId,
    String exercicioId, {
    DateTime? de,
    DateTime? ate,
  }) async {
    final resposta = await _dio.get<Map<String, dynamic>>(
      '/progresso/exercicios/$exercicioId',
      queryParameters: {
        'atletaId': atletaId,
        if (de != null) 'de': _soData(de),
        if (ate != null) 'ate': _soData(ate),
      },
    );
    return ProgressoExercicio.doJson(resposta.data!);
  }

  /// Sessões do aluno no período, mais recentes primeiro.
  Future<List<SessaoResumo>> sessoesDoAluno(
    String atletaId, {
    DateTime? de,
    DateTime? ate,
  }) async {
    final resposta = await _dio.get<List<dynamic>>(
      '/sessoes',
      queryParameters: {
        'atletaId': atletaId,
        if (de != null) 'de': _soData(de),
        if (ate != null) 'ate': _soData(ate),
      },
    );
    return (resposta.data ?? [])
        .cast<Map<String, dynamic>>()
        .map(SessaoResumo.doJson)
        .toList();
  }

  static String _soData(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> _executar(
    Future<void> Function() acao, {
    String Function(DioException e)? traduzir,
  }) async {
    try {
      await acao();
    } on DioException catch (e) {
      throw EducadorException((traduzir ?? _traduzir)(e));
    }
  }

  static String _traduzir(DioException e) {
    final status = e.response?.statusCode;
    return switch (status) {
      400 => 'Confira os dados e tente de novo.',
      403 when _travado(e) => 'Confirme seu registro no CREF para continuar.',
      403 => 'Ative o modo educador para convidar alunos.',
      404 => 'Convite não encontrado.',
      409 => 'Este convite não está mais disponível.',
      null => 'Sem conexão. Verifique sua internet e tente de novo.',
      _ => 'Não foi possível concluir. Tente novamente.',
    };
  }

  /// Educador sem habilitação pelo CREF (PBI-106).
  static bool _travado(DioException e) {
    final dados = e.response?.data;
    return dados is Map && dados['type'] == 'educador-nao-habilitado';
  }

  /// Mensagens do encerrar (PBI-104): 409 é o vínculo que já foi encerrado.
  static String _traduzirEncerrar(DioException e) {
    final status = e.response?.statusCode;
    return switch (status) {
      404 || 409 => 'Este vínculo já não está ativo',
      null => 'Sem conexão. Verifique sua internet e tente de novo.',
      _ => 'Não foi possível encerrar. Tente novamente.',
    };
  }

  /// Mensagens específicas do convite por e-mail (POST /vinculos).
  static String _traduzirConvite(DioException e) {
    final status = e.response?.statusCode;
    return switch (status) {
      400 => 'Você não pode convidar a si mesmo.',
      403 when _travado(e) => 'Confirme seu registro no CREF para continuar.',
      403 => 'Ative o modo educador para convidar alunos.',
      // 404: e-mail não existe (mensagem neutra, sem revelar o cadastro).
      404 => 'Não encontramos um aluno com esse e-mail.',
      409 => 'Você já tem um convite ou vínculo ativo com esse aluno.',
      null => 'Sem conexão. Verifique sua internet e tente de novo.',
      _ => 'Não foi possível enviar o convite. Tente novamente.',
    };
  }
}

final educadorRepositoryProvider = Provider<EducadorRepository>(
  (ref) => EducadorRepository(ref.watch(dioProvider)),
);

/// Convites pendentes do usuário logado (aba de convites recebidos).
final convitesPendentesProvider =
    FutureProvider.autoDispose<List<ConvitePendente>>(
  (ref) => ref.watch(educadorRepositoryProvider).listarConvitesPendentes(),
);

/// Educadores com vínculo ativo do aluno logado (PBI-104): "Meus educadores",
/// a linha do Perfil e o "Quem vê" do compartilhamento do corpo (PBI-96).
final educadoresDoAlunoProvider =
    FutureProvider.autoDispose<List<EducadorVinculado>>(
  (ref) => ref.watch(educadorRepositoryProvider).listarEducadores(),
);

/// Verdadeiro se o erro é o 403 do educador sem registro do CREF (PBI-106).
bool erroEducadorTravado(Object erro) {
  if (erro is EducadorException) return erro.mensagem == 'Confirme seu registro no CREF para continuar.';
  if (erro is! DioException || erro.response?.statusCode != 403) return false;
  final dados = erro.response?.data;
  return dados is Map && dados['type'] == 'educador-nao-habilitado';
}

/// Situação do CREF do usuário logado (PBI-106): o Perfil decide por ela se o
/// "Ativar modo educador" abre a verificação e se o educador está travado.
final situacaoCrefProvider = FutureProvider.autoDispose<SituacaoCref>(
  (ref) => ref.watch(educadorRepositoryProvider).obterSituacaoCref(),
);

/// Alunos com vínculo ativo do educador logado.
final alunosProvider = FutureProvider.autoDispose<List<AlunoVinculado>>(
  (ref) => ref.watch(educadorRepositoryProvider).listarAlunos(),
);

// ---- Dados do aluno (PBI-88c), providers family por atletaId ----

/// Exercícios com histórico do aluno (seletor do gráfico na tela do aluno).
final exerciciosDoAlunoProvider = FutureProvider.autoDispose
    .family<List<ExercicioComHistorico>, String>(
  (ref, atletaId) =>
      ref.watch(educadorRepositoryProvider).exerciciosDoAluno(atletaId),
);

/// Exercício selecionado no gráfico da tela do aluno (nulo = nenhum). Como a
/// tela do aluno é autoDispose e só há uma aberta por vez, um provider simples
/// basta (reinicia ao fechar a tela), no mesmo padrão do seletor da aba
/// Progresso.
final exercicioDoAlunoSelecionadoProvider = NotifierProvider.autoDispose<
    ExercicioDoAlunoController, String?>(ExercicioDoAlunoController.new);

class ExercicioDoAlunoController extends Notifier<String?> {
  @override
  String? build() => null;

  void selecionar(String? exercicioId) => state = exercicioId;
}

/// Evolução do exercício selecionado do aluno (90 dias, visão ampla).
final progressoDoAlunoProvider =
    FutureProvider.autoDispose.family<ProgressoExercicio?, String>(
  (ref, atletaId) async {
    final exercicioId = ref.watch(exercicioDoAlunoSelecionadoProvider);
    if (exercicioId == null) return null;
    final hoje = DateTime.now();
    final de = DateTime(hoje.year, hoje.month, hoje.day)
        .subtract(const Duration(days: 90));
    return ref
        .watch(educadorRepositoryProvider)
        .progressoDoAluno(atletaId, exercicioId, de: de);
  },
);

/// Sessões recentes do aluno (últimos 30 dias).
final sessoesDoAlunoProvider =
    FutureProvider.autoDispose.family<List<SessaoResumo>, String>(
  (ref, atletaId) {
    final hoje = DateTime.now();
    final de = DateTime(hoje.year, hoje.month, hoje.day)
        .subtract(const Duration(days: 30));
    return ref.watch(educadorRepositoryProvider).sessoesDoAluno(atletaId, de: de);
  },
);

// ---- Planos do aluno (PBI-88d), providers family por atletaId ----
//
// Reaproveitam o FichasRepository (que já aceita atletaId opcional) em vez de
// duplicar as chamadas no EducadorRepository: planos e fichas são o mesmo
// recurso, só muda o alvo. São famílias próprias para NÃO mexer na aridade dos
// providers de planos do atleta logado (planosProvider/planoDetalheProvider),
// preservando as telas e os testes do atleta. O mapa de invalidação
// (Mudanca.planos) atualiza estes junto dos do atleta.

/// Planos do aluno (modo educador). A tela ordena com [ordenarPlanos].
final planosDoAlunoProvider =
    FutureProvider.autoDispose.family<List<PlanoDaLista>, String>(
  (ref, atletaId) =>
      ref.watch(fichasRepositoryProvider).listarPlanos(atletaId: atletaId),
);

/// Detalhe de um plano do aluno (com as fichas), por (atletaId, planoId).
final planoDoAlunoDetalheProvider = FutureProvider.autoDispose
    .family<PlanoDetalhe, ({String atletaId, String planoId})>(
  (ref, arg) => ref
      .watch(fichasRepositoryProvider)
      .obterDetalhePlano(arg.planoId, atletaId: arg.atletaId),
);
