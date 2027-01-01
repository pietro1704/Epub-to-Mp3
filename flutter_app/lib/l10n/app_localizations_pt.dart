// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get appTitle => 'Epub para MP3';

  @override
  String get convertTitle => 'Converter';

  @override
  String get settingsTitle => 'Configurações';

  @override
  String get navSettings => 'Ajustes';

  @override
  String get readingPreferencesTitle => 'Preferências de leitura';

  @override
  String get readerSettingsTitle => 'Leitor';

  @override
  String get readingModeDefault => 'Padrão para todos os livros';

  @override
  String get readingModeBook => 'Só para este livro';

  @override
  String get readingUseDefault => 'Usar o padrão';

  @override
  String get readingSpeedLabel => 'Velocidade da narração';

  @override
  String get readingDefaultHint =>
      'As mudanças valem para todo livro sem ajustes próprios.';

  @override
  String get readingBookHint =>
      'As mudanças valem só para este livro. Desligue para voltar ao padrão.';

  @override
  String get readingBookScopeToggle => 'Usar estes ajustes só neste livro';

  @override
  String get readerLayoutScrolling => 'Rolagem';

  @override
  String get readerLayoutChapterScrolling => 'Rolagem por capítulo';

  @override
  String get readerLayoutPaginated => 'Paginado';

  @override
  String get readerThemeAuto => 'Padrão';

  @override
  String get readerThemeLight => 'Claro';

  @override
  String get readerThemeSepia => 'Sépia';

  @override
  String get readerThemeParchment => 'Pergaminho';

  @override
  String get readerThemePaper => 'Papel';

  @override
  String get readerThemeDark => 'Escuro';

  @override
  String get readerThemeBlack => 'Preto';

  @override
  String get readerThemeCustom => 'Personalizado';

  @override
  String get readerFontSerif => 'Serifada';

  @override
  String get readerFontFamilyLabel => 'Família';

  @override
  String get readerUseBookFont => 'Usar fonte do livro';

  @override
  String get readerFontSans => 'Sem serifa';

  @override
  String get readerFontMono => 'Mono';

  @override
  String get fontSizeLabel => 'Tamanho da fonte';

  @override
  String get themeLabel => 'Tema';

  @override
  String get jobsTitle => 'Conversões';

  @override
  String get noJobs => 'Nenhuma conversão ainda';

  @override
  String get conversionLogTitle => 'Registro da conversão';

  @override
  String get conversionJobLabel => 'Conversão';

  @override
  String get conversionLastRecordedState => 'Último estado registrado';

  @override
  String conversionLastRecordedStateValue(String state) {
    return 'Último estado registrado: $state';
  }

  @override
  String get conversionLastUpdated => 'Última atualização';

  @override
  String conversionRecordedAudioPath(String path) {
    return 'Caminho registrado do áudio: $path';
  }

  @override
  String conversionUnreadableRecords(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Não foi possível ler $count registros de conversão salvos.',
      one: 'Não foi possível ler 1 registro de conversão salvo.',
    );
    return '$_temp0';
  }

  @override
  String get conversionStatusPending => 'Pendente';

  @override
  String get conversionStatusRunning => 'Convertendo';

  @override
  String get conversionStatusCompleted => 'Concluída';

  @override
  String get conversionStatusFailed => 'Falhou';

  @override
  String get conversionStatusCancelled => 'Cancelada';

  @override
  String get conversionStatusUnknown => 'Desconhecido';

  @override
  String conversionHistorySaveWarning(String error) {
    return 'Conversão concluída, mas não foi possível salvar o histórico: $error';
  }

  @override
  String get refresh => 'Atualizar';

  @override
  String get readerTitle => 'Leitor';

  @override
  String get tocTitle => 'Capítulos';

  @override
  String get downloadAll => 'Baixar tudo';

  @override
  String get play => 'Reproduzir';

  @override
  String get pause => 'Pausar';

  @override
  String get next => 'Próximo';

  @override
  String get previous => 'Anterior';

  @override
  String get libraryTitle => 'Biblioteca';

  @override
  String get libraryEmpty => 'Sua biblioteca está vazia';

  @override
  String get addBook => 'Adicionar livro';

  @override
  String get openBook => 'Abrir livro';

  @override
  String get importBookFile => 'Importar arquivo EPUB ou PDF';

  @override
  String get searchPublicBooks => 'Buscar livros clássicos';

  @override
  String get publicBookDownloadFailed =>
      'Não foi possível baixar ou importar este livro. Tente novamente.';

  @override
  String get publicBookSourceOpenFailed =>
      'Não foi possível abrir a página da editora.';

  @override
  String get removeBookTitle => 'Remover livro';

  @override
  String removeBookMessage(String title) {
    return 'Remover \"$title\" da biblioteca? O arquivo não será excluído.';
  }

  @override
  String get cancel => 'Cancelar';

  @override
  String get remove => 'Remover';

  @override
  String get pickBookToRead => 'Escolha um livro para ler';

  @override
  String get pickBookToReadDescription =>
      'Importe um EPUB ou escolha um livro da sua biblioteca para começar a ler.';

  @override
  String get browseLibrary => 'Explorar Biblioteca';

  @override
  String get parsingBook => 'Abrindo livro…';

  @override
  String get parsingFailed => 'Não foi possível abrir este livro';

  @override
  String get retry => 'Tentar novamente';

  @override
  String get audioEngineSection => 'Motor de áudio';

  @override
  String get useBuiltInEngineDesc =>
      'Sintetiza capítulos neste dispositivo. Sem servidor necessário.';

  @override
  String get fontLabel => 'Fonte';

  @override
  String get layoutLabel => 'Layout';

  @override
  String get lineSpacingLabel => 'Espaçamento entre linhas';

  @override
  String get marginLabel => 'Margem';

  @override
  String get readerShowPageNumbers => 'Mostrar números de página';

  @override
  String get readerPageTurnStyle => 'Virada de página';

  @override
  String get pageTurnFlip => 'Virar';

  @override
  String get pageTurnSlide => 'Deslizar';

  @override
  String get pageTurnNone => 'Normal';

  @override
  String get readerAlignmentLabel => 'Alinhamento';

  @override
  String get readerAlignmentJustified => 'Justificado';

  @override
  String get readerAlignmentLeft => 'Esquerda';

  @override
  String get autoScrollLabel => 'Rolagem automática';

  @override
  String get autoScrollDesc => 'Rolar texto para acompanhar a reprodução';

  @override
  String get readerAudioTracking => 'Acompanhar leitura';

  @override
  String get readerAudioTrackingDescription =>
      'Destacar a frase e a palavra enquanto o áudio estiver tocando.';

  @override
  String get playbackSection => 'Reprodução';

  @override
  String get narrateQuotationMarks => 'Narrar aspas';

  @override
  String get narrateQuotationMarksDescription =>
      'Dizer “abre aspas” e “fecha aspas” nas citações.';

  @override
  String get narrateParentheses => 'Narrar parênteses';

  @override
  String get readerPunctuationNarrationTitle =>
      'Narração da pontuação (este livro)';

  @override
  String get narrateDashes => 'Narrar travessões';

  @override
  String get narrateColons => 'Narrar dois-pontos';

  @override
  String get narrateParenthesesDescription =>
      'Dizer “abre parênteses” e “fecha parênteses” no texto entre parênteses.';

  @override
  String get settingsAdvancedSection => 'Avançado';

  @override
  String get exportPerformanceDiagnostics =>
      'Exportar diagnósticos de desempenho';

  @override
  String get exportPerformanceDiagnosticsDescription =>
      'Compartilhe observações locais e privadas de tempo para suporte.';

  @override
  String get exportPerformanceDiagnosticsError =>
      'Não foi possível exportar os diagnósticos de desempenho.';

  @override
  String get aboutSection => 'Sobre';

  @override
  String get bundleIdentifierLabel => 'Identificador do pacote';

  @override
  String get platformLabel => 'Plataforma';

  @override
  String get readerPrefsFooter =>
      'Estas preferências se aplicam a todos os livros da biblioteca.';

  @override
  String nOfSteps(int n, int total) {
    return '$n de $total';
  }

  @override
  String get sortLastPlayed => 'Lidos ou tocados recentemente';

  @override
  String get sortLastOpened => 'Último aberto';

  @override
  String get sortTitle => 'Título';

  @override
  String get sortDateAdded => 'Data de adição';

  @override
  String get libraryEmptyDesc =>
      'Toque em + para importar um EPUB ou PDF, ou compartilhe de outro app.';

  @override
  String get offlineReady => 'Offline';

  @override
  String get cachingLabel => 'Cacheando';

  @override
  String get removeFromLibrary => 'Remover livro';

  @override
  String get chooseBackupFolder => 'Escolher pasta de backup';

  @override
  String get backUpNow => 'Fazer backup agora';

  @override
  String get desktopBackupSaved => 'Backup salvo.';

  @override
  String get restoreFromBackup => 'Restaurar do backup';

  @override
  String desktopRestoreDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count livros restaurados.',
      one: '1 livro restaurado.',
    );
    return '$_temp0';
  }

  @override
  String get desktopRestoreFailed =>
      'Não foi possível restaurar o backup. Escolha um arquivo de backup do EpubToMp3.';

  @override
  String get desktopBackupFailed =>
      'Não foi possível salvar o backup. Confira a pasta e os arquivos dos livros.';

  @override
  String get libraryExcludeFromBackup => 'Não incluir no backup';

  @override
  String get libraryIncludeInBackup => 'Incluir no backup';

  @override
  String get libraryBackupChangeFailed =>
      'Não foi possível alterar a opção de backup deste livro.';

  @override
  String get libraryDownloadWholeBook => 'Baixar livro inteiro';

  @override
  String get readerMoreOptions => 'Mais opções do leitor';

  @override
  String get conversionFailed => 'Falha na conversão';

  @override
  String get bookLanguageUncertain =>
      'Não foi possível detectar o idioma do livro. Escolha o idioma em Converter e tente novamente.';

  @override
  String get downloading => 'Baixando…';

  @override
  String get downloadComplete => 'Download concluído';

  @override
  String chaptersConverted(int n, int total) {
    return '$n de $total capítulos';
  }

  @override
  String get drmFootnote =>
      'Livros com DRM (ex: Google Play ou Kindle) não podem ser abertos.';

  @override
  String get saveForOffline => 'Salvar';

  @override
  String get searchInBook => 'Pesquisar';

  @override
  String get noResults => 'Nenhum resultado';

  @override
  String get done => 'Feito';

  @override
  String get searchResultsCapped => 'Mostrando os primeiros 100 resultados';

  @override
  String get libraryColumns => 'Colunas';

  @override
  String get bookLanguageTitle => 'Idioma do livro';

  @override
  String get bookLanguageAutomatic => 'Detecção automática';

  @override
  String get bookLanguageHelp =>
      'Esta escolha vale para este livro ou trecho. Selecione Detecção automática para remover sua correção.';

  @override
  String get bookLanguageInconclusive =>
      'Não foi possível identificar o idioma após analisar outros trechos. Escolha o idioma deste livro ou trecho.';

  @override
  String get bookLanguageMenu => 'Idioma do livro';

  @override
  String get bookLanguageAnalyzing => 'Analisando o livro…';

  @override
  String bookLanguageSummaryMain(String language, int percent) {
    return '$language $percent%';
  }

  @override
  String bookLanguageSummaryMainOnly(String language) {
    return '$language';
  }

  @override
  String bookLanguageSummaryWritten(String languages) {
    return 'Também escrito em $languages';
  }

  @override
  String bookLanguageSummaryQuoted(String languages) {
    return 'Citações em $languages';
  }

  @override
  String bookLanguageConflict(String declared, String detected) {
    return 'O arquivo diz $declared; o texto está em $detected.';
  }

  @override
  String get bookLanguageDetectedSection => 'Neste livro';

  @override
  String get sortLibrary => 'Ordenar biblioteca';

  @override
  String get playbackPosition => 'Posição de reprodução';

  @override
  String get playbackSpeed => 'Velocidade de reprodução';

  @override
  String get playerPreviousChapter => 'Capítulo anterior';

  @override
  String get playerNextChapter => 'Próximo capítulo';

  @override
  String get sleepTimer => 'Timer de sono';

  @override
  String get sleepTimerOff => 'Desligado';

  @override
  String sleepTimerMinutes(int minutes) {
    return '$minutes minutos';
  }

  @override
  String get sleepTimerHour => '1 hora';

  @override
  String get albumArt => 'Capa do álbum';

  @override
  String get closePlayer => 'Fechar reprodutor';

  @override
  String get tableOfContents => 'Sumário';

  @override
  String get allFilter => 'Todos os livros';

  @override
  String get searchLibrary => 'Buscar na biblioteca';

  @override
  String get addNoteHint => 'Adicionar nota…';

  @override
  String get save => 'Salvar';

  @override
  String get addBookmark => 'Adicionar marcador';

  @override
  String get bookmarkAdded => 'Marcador adicionado';

  @override
  String get sizeLabel => 'Tamanho';

  @override
  String get noContentAvailable => 'Nenhum conteúdo disponível';

  @override
  String errorWithMessage(String message) {
    return 'Erro: $message';
  }

  @override
  String get platformAndroid => 'Android';

  @override
  String get off => 'Desligado';

  @override
  String get ttsPrimaryNarration => 'Modelo de voz';

  @override
  String get ttsSecondaryNarration => 'Voz secundária';

  @override
  String get ttsFaberOffline => 'Faber medium · Sem internet';

  @override
  String get ttsAutomaticPiper => 'Piper · Idioma do livro';

  @override
  String get ttsDetectLanguage => 'Detectar pelo livro';

  @override
  String get ttsEdgeOnline => 'Edge · Online';

  @override
  String get ttsNoSecondary => 'Nenhuma';

  @override
  String get ttsSystemOffline => 'Voz do sistema · Alternativa offline';

  @override
  String get ttsUseRecommendedDefaults =>
      'Usar Piper no idioma do livro com voz do sistema como alternativa';

  @override
  String get ttsAllowOnlineSecondary => 'Permitir reserva online';

  @override
  String get ttsOnlineSecondaryDescription =>
      'Envie os trechos que falharem ao Edge somente quando esta opção estiver ativada. O Edge usa um endpoint não oficial da Microsoft que pode deixar de funcionar; valem os termos da Microsoft.';

  @override
  String get ttsAutomaticSystemFallback =>
      'Voz do sistema como alternativa automática';

  @override
  String get ttsAutomaticSystemFallbackDescription =>
      'Se as vozes selecionadas falharem, tente uma voz instalada do sistema. Desative para usar apenas as vozes selecionadas.';

  @override
  String get ttsFootnoteNarration => 'Ler notas de rodapé no texto';

  @override
  String get ttsFootnoteNarrationDescription =>
      'Cada nota é lida onde é citada, entre os avisos \"Início/Fim da nota de rodapé N\". Desative para pular as notas.';

  @override
  String get ttsEngineSystem => 'Voz do sistema';

  @override
  String get ttsEnginePiper => 'Piper';

  @override
  String get ttsEngineEdge => 'Edge (online)';

  @override
  String get ttsVoiceBookLanguage => 'Idioma do livro';

  @override
  String get ttsVoiceSystem => 'Voz instalada no sistema';

  @override
  String get ttsVoiceEdge => 'Voz online';

  @override
  String get ttsUsePreferences => 'Usar preferências';

  @override
  String get ttsAllowJobSecondary =>
      'Permitir a voz secundária configurada nesta conversão';

  @override
  String manualChapterProgress(int completed, int total) {
    return 'Capítulos: $completed de $total';
  }

  @override
  String manualPlayChapter(int number) {
    return 'Reproduzir o capítulo $number';
  }

  @override
  String manualCurrentChapter(int number) {
    return 'Convertendo o capítulo $number';
  }

  @override
  String activeVoice(String name) {
    return 'Voz ativa: $name';
  }

  @override
  String activeVoiceSystem(String name) {
    return 'Voz ativa: $name (voz do sistema)';
  }

  @override
  String ttsActualVoices(String voices) {
    return 'Voz utilizada: $voices';
  }

  @override
  String get ttsSecondaryUsedNotice =>
      'Usando a voz secundária. A voz principal será tentada novamente periodicamente.';

  @override
  String get platformVoiceNotice => 'Usando a voz do sistema neste trecho.';

  @override
  String platformVoiceNoticeEngine(String engine) {
    return 'Usando a voz do sistema ($engine) neste trecho.';
  }

  @override
  String get localAudioStorage => 'Áudio baixado no dispositivo';

  @override
  String get localAudioStorageHint =>
      'O áudio baixado e ouvido é mantido até você removê-lo.';

  @override
  String get removeAudioTitle => 'Remover o áudio baixado?';

  @override
  String get removeAudioMessage =>
      'O livro, a posição de leitura e as anotações serão mantidos.';

  @override
  String get originalTypography => 'Tipografia original do livro';

  @override
  String get seekForwardInterval => 'Avançar';

  @override
  String get seekBackwardInterval => 'Retroceder';

  @override
  String get remoteButtonModeTitle => 'Botões de próximo e anterior';

  @override
  String get remoteButtonModeDescription =>
      'O que fazem os botões do carro, dos fones e da tela de bloqueio.';

  @override
  String get remoteButtonModeChapter => 'Capítulo';

  @override
  String get remoteButtonModeSeconds => 'Pular segundos';

  @override
  String get resumeRewindShort => 'Voltar após pausa curta';

  @override
  String get resumeRewindLong => 'Voltar após pausa longa';

  @override
  String get resumeRewindOff => 'Desligado';

  @override
  String get resumeRewindFooter =>
      'Ao retomar um livro pausado por menos de 5 minutos (breve), 5 minutos ou mais (curta) ou 1 dia ou mais (longa), o áudio volta esse tempo, nunca antes do início do capítulo. A pausa breve não volta se você mudou de lugar. Cada livro guarda o próprio momento da pausa e pode usar valores próprios nos ajustes do leitor.';

  @override
  String get resumeRewindMicro => 'Voltar após pausa breve';

  @override
  String readerResumeRewindDefault(String value) {
    return 'Usar padrão ($value)';
  }

  @override
  String fallbackChapterName(int number) {
    return 'Capítulo $number';
  }

  @override
  String get ttsManualModelUnavailable =>
      'Não foi possível preparar este modelo de narração.';

  @override
  String get readerBookVoiceTitle => 'Voz para este livro';

  @override
  String get readerNarrationModel => 'Modelo de narração';

  @override
  String get readerFootnotes => 'Notas de rodapé';

  @override
  String get readerFootnotesEmpty => 'Este capítulo não tem notas de rodapé.';

  @override
  String get openReaderAtPlayback => 'Abrir o leitor na posição do áudio';

  @override
  String get backToFollowing => 'Voltar ao acompanhamento';

  @override
  String get goToNarratedPage => 'Ir para a leitura';

  @override
  String get readerAppearance => 'Ajustes de leitura';

  @override
  String get readerPlayFromHere => 'Tocar daqui';

  @override
  String get pdfAudioUnavailable =>
      'O áudio não está disponível para este texto.';

  @override
  String get errorPdfOcrRequired =>
      'Este PDF não tem texto selecionável em nenhuma página (parece digitalizado). Ele só pode ser narrado depois que o texto for reconhecido (OCR).';

  @override
  String pdfPagesSkipped(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Pulamos $count páginas do PDF sem texto selecionável (capa, imagens ou páginas em branco). Narramos o restante do livro.',
      one: 'Pulamos 1 página do PDF sem texto selecionável (capa, imagem ou página em branco). Narramos o restante do livro.',
    );
    return '$_temp0';
  }

  @override
  String get errorNoReadableText =>
      'Não foi possível extrair texto legível deste livro.';

  @override
  String get errorEngineUnavailable =>
      'O conversor de voz está indisponível. Reinstale o app ou tente novamente.';

  @override
  String get errorModelMissing =>
      'O modelo de narração selecionado não está instalado. Instale-o nos Ajustes.';

  @override
  String get errorNoOfflineVoice =>
      'Nenhuma voz offline para o idioma deste livro está instalada neste aparelho. Instale um modelo de voz nos Ajustes ou adicione uma voz offline do sistema.';

  @override
  String get errorModelLanguage =>
      'Este modelo não suporta o idioma deste livro. Escolha um modelo compatível.';

  @override
  String get errorUnsupportedEngine =>
      'O mecanismo de voz selecionado não é compatível.';

  @override
  String get errorSpeechTimeout =>
      'A voz demorou demais para responder. Tente novamente.';

  @override
  String get errorNetwork =>
      'Não foi possível conectar. Verifique a conexão e tente novamente.';

  @override
  String get errorRateLimited =>
      'O serviço de voz está ocupado. Tente novamente em instantes.';

  @override
  String get errorInputUnreadable =>
      'Não foi possível ler este livro. O arquivo pode estar danificado.';

  @override
  String get errorUnsupportedInput => 'Este tipo de arquivo não é compatível.';

  @override
  String get errorConversionGeneric =>
      'Não foi possível converter o livro em áudio. Tente novamente. Os detalhes técnicos estão nos logs.';

  @override
  String get errorEdgeConsentRequired =>
      'As vozes online do Edge precisam da sua permissão. Ative “Permitir reserva online” em Ajustes ou escolha uma voz local e tente novamente.';

  @override
  String get modelsTitle => 'Modelos';

  @override
  String get readerVoiceModels => 'Modelos de voz';

  @override
  String get modelsSubtitle => 'Escolha a narração de cada idioma de livro';

  @override
  String get modelsLanguagesTitle => 'Idiomas';

  @override
  String get modelsSystemLanguages => 'Idiomas do sistema';

  @override
  String get modelsPopularLanguages => 'Mais populares';

  @override
  String get modelsOtherLanguages => 'Todos os idiomas';

  @override
  String get modelsSystemSection => 'Sistema';

  @override
  String get modelsSystemVoice => 'Voz do sistema';

  @override
  String get modelsPiperSection => 'Piper (neste dispositivo)';

  @override
  String get modelsEdgeSection => 'Edge (online)';

  @override
  String get modelsVoiceForEachLanguage => 'Voz de cada idioma';

  @override
  String get modelsAllLanguages => 'Todos os idiomas';

  @override
  String get modelsNeedsVoice =>
      'Um livro da sua biblioteca precisa de uma voz para este idioma';

  @override
  String get modelsRootNoVoice => 'Nenhuma voz instalada';

  @override
  String get modelsRootSystem => 'Sistema';

  @override
  String get modelLicenceUnknown => 'Licença desconhecida';

  @override
  String modelLicencePartial(String licence) {
    return 'Licença do conjunto de dados $licence (evidência parcial)';
  }

  @override
  String modelLicenceCreatorDeclared(String licence) {
    return 'Licença do modelo $licence (declarada pelo criador)';
  }

  @override
  String modelsSizeMb(int size) {
    return '$size MB';
  }

  @override
  String get modelsAutomatic => 'Automático';

  @override
  String get modelsAutomaticDesc =>
      'Usa o melhor modelo instalado para o livro';

  @override
  String get modelsLocalSection => 'Neste dispositivo';

  @override
  String get modelsOnlineSection => 'Online';

  @override
  String get modelsOnlineNeedsConsent =>
      'Ative “Permitir reserva online” em Ajustes para usar vozes online';

  @override
  String get voiceSampleTooltip => 'Ouvir amostra da voz';

  @override
  String get voiceSamplePreparing =>
      'Preparando uma amostra curta com a voz instalada…';

  @override
  String get voiceSampleStop => 'Parar amostra';

  @override
  String get voiceSampleFailed => 'Não foi possível reproduzir a amostra.';

  @override
  String get modelsNotInstalled => 'Toque para baixar e usar';

  @override
  String get modelsEmpty => 'Nenhum modelo disponível para este dispositivo';

  @override
  String get modelsLoadFailed => 'Não foi possível carregar a lista de modelos';

  @override
  String modelsRowSubtitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count modelos',
      one: '1 modelo',
    );
    return '$_temp0';
  }

  @override
  String modelsMissingTitle(String language) {
    return 'Sem modelo de narração para $language';
  }

  @override
  String get modelsMissingBody =>
      'Instale um modelo de narração para este idioma e tente novamente.';

  @override
  String get modelsMissingAction => 'Abrir Modelos';

  @override
  String bookLanguagesMissingModels(String languages) {
    return 'Este livro também tem trechos em $languages. Não há voz instalada para eles, então serão lidos com a voz principal.';
  }

  @override
  String get convertChooseFile => 'Escolher EPUB ou PDF';

  @override
  String get convertEngine => 'Mecanismo';

  @override
  String get convertVoice => 'Voz';

  @override
  String get convertLanguage => 'Idioma';

  @override
  String get convertLanguageOptional =>
      'Código de idioma (ex.: en, pt) — opcional';

  @override
  String get convertLanguagePortuguese => 'Português';

  @override
  String get convertLanguageEnglish => 'Inglês';

  @override
  String get convertLanguageSpanish => 'Espanhol';

  @override
  String get convertChapterRange =>
      'Intervalo de capítulos (ex.: 3-7) — opcional';

  @override
  String get convertChapterRangeHelp =>
      'Deixe vazio para converter o livro inteiro.';

  @override
  String get convertChapterPicker => 'Capítulos';

  @override
  String get convertChapterPickerAll => 'Todos os capítulos';

  @override
  String get convertChapterPickerRange => 'Intervalo';

  @override
  String get convertChapterPickerFrom => 'De';

  @override
  String get convertChapterPickerTo => 'Até';

  @override
  String get convertChapterPickerFromA11y => 'Primeiro capítulo';

  @override
  String get convertChapterPickerToA11y => 'Último capítulo';

  @override
  String get convertChapterPickerNoBook =>
      'Escolha um livro para selecionar os capítulos.';

  @override
  String get convertOptions => 'Opções';

  @override
  String get convertOptionsManagedLocally =>
      'As opções de capa e de processamento de áudio são definidas pelo conversor local.';

  @override
  String get convertIncludeCover => 'Incluir capa';

  @override
  String get convertNormalizeAudio => 'Normalizar áudio';

  @override
  String get convertClearCache => 'Limpar cache antes da execução';

  @override
  String get convertForceReprocess => 'Forçar reprocessamento';

  @override
  String get convertStart => 'Iniciar conversão';

  @override
  String get convertHistory => 'Histórico';

  @override
  String get convertAddToQueue => 'Adicionar à fila';

  @override
  String get convertQueueWaiting => 'Aguardando';

  @override
  String get convertQueuePaused => 'Pausada';

  @override
  String get convertQueueRunning => 'Convertendo';

  @override
  String get convertQueueDone => 'Concluído';

  @override
  String get convertQueueFailed => 'Falhou';

  @override
  String get convertQueueCancelled => 'Cancelado';

  @override
  String get convertQueuePause => 'Pausar';

  @override
  String get convertQueueResume => 'Retomar';

  @override
  String get convertQueueReorder => 'Reordenar';

  @override
  String get tocDownloadAll => 'Baixar para uso offline';

  @override
  String get tocCancelDownloads => 'Cancelar downloads';

  @override
  String get tocRetryFailed => 'Tentar novamente os capítulos com falha';

  @override
  String get tocRemoveDownloads => 'Remover downloads';

  @override
  String get tocRemoveDownloadsMessage =>
      'Todos os MP3s baixados deste livro serão deletados.';

  @override
  String get tocDownloaded => 'baixado';

  @override
  String get tocAudioPreparing => 'Preparando áudio';

  @override
  String get tocDownloadChapter => 'Baixar capítulo';

  @override
  String get tocRemoveDownload => 'Remover download';

  @override
  String tocRemoveDownloadMessage(String chapter) {
    return 'Remover o MP3 baixado de \"$chapter\"? Você poderá baixá-lo novamente depois.';
  }

  @override
  String get tocDownloadFailed => 'Falha no download';

  @override
  String get tocAudioReady => 'Áudio pronto';

  @override
  String get tocAudioConverting => 'Convertendo áudio';

  @override
  String get tocAudioFailed => 'Áudio com falha';

  @override
  String get readerHighlight => 'Marcar trecho';

  @override
  String get readerAddNote => 'Adicionar nota';

  @override
  String get readerRemoveHighlight => 'Remover marcação';

  @override
  String get readerPassageLanguage => 'Idioma do trecho';

  @override
  String libraryMetaProgress(int percent, int current, int total) {
    return '$percent% · cap. $current de $total';
  }

  @override
  String libraryMetaPageProgress(int percent, int current, int total) {
    return '$percent% · pág. $current de $total';
  }

  @override
  String get libraryMetaAudioNone => 'Não convertido';

  @override
  String libraryMetaAudioPartial(int done, int total) {
    return 'Áudio $done de $total';
  }

  @override
  String get libraryMetaAudioComplete => 'Áudio completo';

  @override
  String libraryMetaPages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count páginas',
      one: '1 página',
    );
    return '$_temp0';
  }

  @override
  String libraryMetaChapters(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count capítulos',
      one: '1 capítulo',
    );
    return '$_temp0';
  }

  @override
  String libraryMetaAdded(String date) {
    return 'Adicionado $date';
  }

  @override
  String libraryMetaLastRead(String date) {
    return 'Lido $date';
  }

  @override
  String get silenceTrimLabel => 'Corte de silêncio';

  @override
  String get silenceTrimDescription =>
      'Pausas mais curtas no áudio novo. O áudio existente só muda ao converter de novo. Títulos e fins de capítulo mantêm as pausas.';

  @override
  String get silenceTrimOff => 'Desligado';

  @override
  String get silenceTrimLight => 'Leve';

  @override
  String get silenceTrimMedium => 'Médio';

  @override
  String get silenceTrimStrong => 'Forte';

  @override
  String get chapterRename => 'Renomear capítulo';

  @override
  String get chapterRenameReset => 'Usar o nome automático';

  @override
  String get chapterRenameSave => 'Salvar';

  @override
  String get resumeChoiceTitle => 'Continuar de onde?';

  @override
  String resumeChoiceMessage(String reader, String audio, String time) {
    return 'Você está no cap. $reader. O áudio parou no cap. $audio ($time).';
  }

  @override
  String resumeChoiceFromHere(String reader) {
    return 'Ouvir daqui (cap. $reader)';
  }

  @override
  String resumeChoiceBackToAudio(String audio, String time) {
    return 'Voltar ao áudio (cap. $audio, $time)';
  }

  @override
  String pdfResumeChoiceMessage(String reader, String audio, String time) {
    return 'Você está na pág. $reader. O áudio parou na pág. $audio ($time).';
  }

  @override
  String pdfResumeChoiceFromHere(String reader) {
    return 'Ouvir daqui (pág. $reader)';
  }

  @override
  String pdfResumeChoiceBackToAudio(String audio, String time) {
    return 'Voltar ao áudio (pág. $audio, $time)';
  }

  @override
  String get manualAddToLibrary => 'Adicionar à biblioteca';

  @override
  String get manualAddedToLibrary => 'Adicionado à biblioteca com o áudio.';

  @override
  String get manualExportAudio => 'Exportar áudio';

  @override
  String get manualExportOneFile => 'Um arquivo para o livro todo';

  @override
  String get manualExportPerChapter => 'Um arquivo por capítulo (NN - título)';

  @override
  String get manualExportNeedsPiper =>
      'A exportação em MP3 precisa da voz Piper. Este áudio não foi narrado com Piper.';

  @override
  String get manualExportChooseFolder => 'Escolher pasta';

  @override
  String manualExportDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count arquivos exportados.',
      one: '1 arquivo exportado.',
    );
    return '$_temp0';
  }

  @override
  String get manualExportFailed => 'Não foi possível exportar o áudio.';

  @override
  String get readerLinkUnavailable => 'Este link não tem destino no livro.';

  @override
  String get readerLinkGoToPosition => 'Ir para a posição';

  @override
  String ocrRecognizingPage(int page, int total) {
    return 'Reconhecendo texto: pág. $page de $total';
  }

  @override
  String get storageTotal => 'Total';

  @override
  String get noDownloadedBooks => 'Nenhum livro baixado';

  @override
  String get clearAllDownloads => 'Limpar todos os downloads dos livros';

  @override
  String get clearAllDownloadsConfirmTitle => 'Limpar todos os downloads?';

  @override
  String get clearAllDownloadsConfirmMessage =>
      'Todos os MP3s offline e caches de áudio gerados dos capítulos serão apagados.';

  @override
  String removeBookDownloadConfirmMessage(String title) {
    return 'O áudio baixado de $title será removido deste dispositivo.';
  }

  @override
  String storageUnrecognizedAudioMessage(int count) {
    return 'O áudio que não pôde ser identificado com segurança foi preservado. Pastas preservadas: $count.';
  }

  @override
  String playerRemaining(String time) {
    return '$time restantes';
  }

  @override
  String get playerPreparingAudio => 'Preparando áudio…';

  @override
  String get modelInstallPreparing => 'Preparando download';

  @override
  String modelInstallDownloading(int percent) {
    return 'Baixando · $percent%';
  }

  @override
  String modelInstallDownloadingDetail(int percent, String speed, String eta) {
    return 'Baixando · $percent% · $speed/s · faltam $eta';
  }

  @override
  String get modelInstallVerifying => 'Verificando download';

  @override
  String get modelInstallPublishing => 'Instalando modelo verificado';

  @override
  String get modelInstallCompleted => 'Instalação concluída';

  @override
  String get modelInstallCancelled => 'Instalação cancelada';

  @override
  String get modelInstallFailed => 'Falha na instalação';

  @override
  String modelRemoveConfirmTitle(String model) {
    return 'Remover $model?';
  }

  @override
  String get modelRemoveConfirmMessage =>
      'Somente os arquivos instalados deste modelo serão removidos.';

  @override
  String get storageSection => 'Armazenamento';

  @override
  String get storageUsage => 'Espaço usado';

  @override
  String get storageOfflineAudio => 'Áudio baixado de audiolivros';

  @override
  String get storageTemporaryAudio => 'Áudio temporário gerado';

  @override
  String get storageFooter =>
      'A barra inclui MP3s offline e cache TTS gerado. O limite padrão é 2 GB.';

  @override
  String get storageRefresh => 'Atualizar uso de espaço';

  @override
  String get manageDownloads => 'Gerenciar downloads dos livros';

  @override
  String get manageDownloadsDescription =>
      'Veja ou remova o áudio baixado por livro';

  @override
  String get clearTemporaryAudio => 'Limpar áudio temporário gerado';

  @override
  String get clearTemporaryAudioConfirmTitle => 'Limpar áudio temporário?';

  @override
  String get clearTemporaryAudioConfirmMessage =>
      'O áudio gerado que não foi baixado será removido. O áudio baixado dos audiolivros permanecerá.';

  @override
  String get storageRemovalFailedTitle =>
      'Não foi possível concluir a remoção dos áudios';

  @override
  String get storageRemovalFailedMessage =>
      'Alguns arquivos podem já ter sido removidos. Verifique o armazenamento e as permissões e tente novamente.';

  @override
  String get insufficientStorageTitle => 'Espaço cheio';

  @override
  String get insufficientStorageMessage =>
      'Não há espaço livre suficiente para continuar criando o áudio. Gerencie os downloads dos livros para liberar espaço; os downloads existentes permanecerão até você removê-los.';

  @override
  String playerEstimatedRemaining(String time) {
    return 'Aproximadamente $time restantes';
  }

  @override
  String playerChapterOf(int current, int total) {
    return 'Capítulo $current de $total';
  }

  @override
  String get playerDivergenceListen => 'Ouvir desta página';

  @override
  String playerDivergenceListenPage(int page) {
    return 'Ouvir desta página (p. $page)';
  }

  @override
  String get playerDivergenceReturn => 'Voltar ao áudio';

  @override
  String get modelStateNotInspected => 'Status não verificado';

  @override
  String get modelStateNotInstallable => 'Não instalável';

  @override
  String get modelStateNotInstalled => 'Não instalado';

  @override
  String get modelStateCorrupted => 'Instalação corrompida';

  @override
  String get modelStateUpdateRequired => 'Atualização necessária';

  @override
  String get modelStateInstalled => 'Instalado';

  @override
  String get modelStateReady => 'Pronto';

  @override
  String get modelStateUnavailable => 'Runtime indisponível';

  @override
  String get modelInstallDownloadFailed => 'Falha no download';

  @override
  String get modelInstallVerificationFailed =>
      'Não foi possível verificar o modelo baixado';

  @override
  String modelInstallInsufficientSpace(String required, String available) {
    return 'Espaço insuficiente: $required necessários, $available disponíveis';
  }

  @override
  String get modelInstallTermsRequired =>
      'Aceite os termos atuais do modelo antes da instalação.';

  @override
  String get modelTermsAcceptTitle => 'Aceitar termos do modelo';

  @override
  String get modelTermsAccept => 'Aceitar termos';

  @override
  String get modelActionRevokeTerms => 'Revogar aceite dos termos';

  @override
  String get playbackFooter =>
      'Estes intervalos valem para mini player, player completo e controles de mídia do sistema.';

  @override
  String get resumePlaybackOnOpenTitle => 'Retomar a reprodução ao abrir o app';

  @override
  String get resumePlaybackOnOpenDescription =>
      'Um livro parado no meio continua a tocar de onde você parou ao abrir o app.';

  @override
  String get settingsProjectOnGithub => 'Projeto no GitHub';

  @override
  String get discoveryLanguageAll => 'Todos os idiomas';

  @override
  String get discoveryLanguagePt => 'Português';

  @override
  String get discoveryLanguageEn => 'Inglês';

  @override
  String get discoveryGutenbergRights =>
      'Project Gutenberg · Domínio público nos EUA. Confira os direitos da edição onde você mora.';

  @override
  String get discoveryWikisourceRights =>
      'Wikisource · Domínio público ou licença livre (CC BY-SA).';

  @override
  String get discoveryBrazilCatalog =>
      'Brasil · Consultar MEC Livros (abre o navegador)';

  @override
  String get discoveryMore => 'Mais resultados';

  @override
  String get discoverySearching => 'Buscando em catálogos de livros…';

  @override
  String get discoverySearchFailed => 'Busca indisponível. Tente novamente.';

  @override
  String get discoverySearchTimedOut =>
      'O catálogo está demorando para responder. Tente novamente em instantes.';

  @override
  String get discoveryGutenbergUnavailable =>
      'A busca do Project Gutenberg está indisponível. Veja as edições verificadas que correspondem à sua busca.';

  @override
  String get keepScreenOnTitle => 'Manter tela ligada';

  @override
  String get keepScreenOnDescription =>
      'A tela não apaga enquanto um livro está aberto no leitor.';

  @override
  String get libraryChangeCover => 'Trocar capa';

  @override
  String get coverTitle => 'Escolher capa';

  @override
  String get coverSearchHint => 'Título e autor';

  @override
  String get coverSearching => 'Procurando capas…';

  @override
  String get coverEmpty =>
      'Nenhuma capa encontrada. Tente outra busca ou escolha uma imagem.';

  @override
  String get coverOffline =>
      'Parece que você está sem conexão. As capas do livro e as suas imagens continuam disponíveis.';

  @override
  String get coverUnavailable =>
      'Nenhuma capa encontrada e algumas fontes não responderam. Tente mais tarde ou escolha uma imagem.';

  @override
  String get coverRecommended => 'Recomendada';

  @override
  String get coverUse => 'Usar esta capa';

  @override
  String get coverChooseImage => 'Escolher imagem…';

  @override
  String get coverRestore => 'Capa original';

  @override
  String get coverFailed => 'Não foi possível usar essa imagem.';

  @override
  String get coverFromBook => 'Do livro';

  @override
  String get coverYourImage => 'Sua imagem';
}
