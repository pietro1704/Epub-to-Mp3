// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appTitle => 'Epub a MP3';

  @override
  String get convertTitle => 'Convertir';

  @override
  String get settingsTitle => 'Configuración';

  @override
  String get navSettings => 'Ajustes';

  @override
  String get readingPreferencesTitle => 'Preferencias de lectura';

  @override
  String get readerSettingsTitle => 'Lector';

  @override
  String get readingModeDefault => 'Predeterminado para todos los libros';

  @override
  String get readingModeBook => 'Solo este libro';

  @override
  String get readingUseDefault => 'Usar el valor predeterminado';

  @override
  String get readingSpeedLabel => 'Velocidad de la narración';

  @override
  String get readingDefaultHint =>
      'Los cambios valen para todo libro sin ajustes propios.';

  @override
  String get readingBookHint =>
      'Los cambios valen solo para este libro. Desactívalo para volver al predeterminado.';

  @override
  String get readingBookScopeToggle => 'Usar estos ajustes solo en este libro';

  @override
  String get readerLayoutScrolling => 'Desplazamiento';

  @override
  String get readerLayoutChapterScrolling => 'Desplazamiento por capítulo';

  @override
  String get readerLayoutPaginated => 'Paginado';

  @override
  String get readerThemeAuto => 'Predeterminado';

  @override
  String get readerThemeLight => 'Claro';

  @override
  String get readerThemeSepia => 'Sepia';

  @override
  String get readerThemeParchment => 'Pergamino';

  @override
  String get readerThemePaper => 'Papel';

  @override
  String get readerThemeDark => 'Oscuro';

  @override
  String get readerThemeBlack => 'Negro';

  @override
  String get readerThemeCustom => 'Personalizado';

  @override
  String get readerFontSerif => 'Serif';

  @override
  String get readerFontFamilyLabel => 'Familia';

  @override
  String get readerUseBookFont => 'Usar fuente del libro';

  @override
  String get readerFontSans => 'Sans';

  @override
  String get readerFontMono => 'Mono';

  @override
  String get fontSizeLabel => 'Tamaño de fuente';

  @override
  String get themeLabel => 'Tema';

  @override
  String get jobsTitle => 'Conversiones';

  @override
  String get noJobs => 'Ninguna conversión aún';

  @override
  String get conversionLogTitle => 'Registro de conversión';

  @override
  String get conversionJobLabel => 'Conversión';

  @override
  String get conversionLastRecordedState => 'Último estado registrado';

  @override
  String conversionLastRecordedStateValue(String state) {
    return 'Último estado registrado: $state';
  }

  @override
  String get conversionLastUpdated => 'Última actualización';

  @override
  String conversionRecordedAudioPath(String path) {
    return 'Ruta registrada del audio: $path';
  }

  @override
  String conversionUnreadableRecords(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'No se pudieron leer $count registros de conversión guardados.',
      one: 'No se pudo leer 1 registro de conversión guardado.',
    );
    return '$_temp0';
  }

  @override
  String get conversionStatusPending => 'Pendiente';

  @override
  String get conversionStatusRunning => 'Convirtiendo';

  @override
  String get conversionStatusCompleted => 'Completada';

  @override
  String get conversionStatusFailed => 'Fallida';

  @override
  String get conversionStatusCancelled => 'Cancelada';

  @override
  String get conversionStatusUnknown => 'Desconocido';

  @override
  String conversionHistorySaveWarning(String error) {
    return 'Conversión completada, pero no se pudo guardar el historial: $error';
  }

  @override
  String get refresh => 'Actualizar';

  @override
  String get readerTitle => 'Lector';

  @override
  String get tocTitle => 'Capítulos';

  @override
  String get downloadAll => 'Descargar todo';

  @override
  String get play => 'Reproducir';

  @override
  String get pause => 'Pausar';

  @override
  String get next => 'Siguiente';

  @override
  String get previous => 'Anterior';

  @override
  String get libraryTitle => 'Biblioteca';

  @override
  String get libraryEmpty => 'Tu biblioteca está vacía';

  @override
  String get addBook => 'Agregar libro';

  @override
  String get openBook => 'Abrir libro';

  @override
  String get importBookFile => 'Importar archivo EPUB o PDF';

  @override
  String get searchPublicBooks => 'Buscar libros clásicos';

  @override
  String get publicBookDownloadFailed =>
      'No se pudo descargar o importar este libro. Inténtalo de nuevo.';

  @override
  String get publicBookSourceOpenFailed =>
      'No se pudo abrir la página de la editorial.';

  @override
  String get removeBookTitle => 'Eliminar libro';

  @override
  String removeBookMessage(String title) {
    return '¿Eliminar \"$title\" de la biblioteca? El archivo no se borrará.';
  }

  @override
  String get cancel => 'Cancelar';

  @override
  String get remove => 'Eliminar';

  @override
  String get pickBookToRead => 'Elige un libro para leer';

  @override
  String get pickBookToReadDescription =>
      'Importa un EPUB o elige un libro de tu biblioteca para empezar a leer.';

  @override
  String get browseLibrary => 'Explorar Biblioteca';

  @override
  String get parsingBook => 'Abriendo libro…';

  @override
  String get parsingFailed => 'No se pudo abrir este libro';

  @override
  String get retry => 'Reintentar';

  @override
  String get audioEngineSection => 'Motor de audio';

  @override
  String get useBuiltInEngineDesc =>
      'Sintetiza capítulos en este dispositivo. Sin servidor necesario.';

  @override
  String get fontLabel => 'Fuente';

  @override
  String get layoutLabel => 'Diseño';

  @override
  String get lineSpacingLabel => 'Interlineado';

  @override
  String get marginLabel => 'Margen';

  @override
  String get readerShowPageNumbers => 'Mostrar números de página';

  @override
  String get readerPageTurnStyle => 'Paso de página';

  @override
  String get pageTurnFlip => 'Voltear';

  @override
  String get pageTurnSlide => 'Deslizar';

  @override
  String get pageTurnNone => 'Ninguna';

  @override
  String get readerAlignmentLabel => 'Alineación';

  @override
  String get readerAlignmentJustified => 'Justificado';

  @override
  String get readerAlignmentLeft => 'Izquierda';

  @override
  String get autoScrollLabel => 'Desplazamiento automático';

  @override
  String get autoScrollDesc => 'Desplazar texto para seguir la reproducción';

  @override
  String get readerAudioTracking => 'Seguir la lectura';

  @override
  String get readerAudioTrackingDescription =>
      'Resaltar la frase y la palabra mientras se reproduce el audio.';

  @override
  String get playbackSection => 'Reproducción';

  @override
  String get narrateQuotationMarks => 'Narrar comillas';

  @override
  String get narrateQuotationMarksDescription =>
      'Decir «abre comillas» y «cierra comillas» alrededor de las citas.';

  @override
  String get narrateParentheses => 'Narrar paréntesis';

  @override
  String get readerPunctuationNarrationTitle =>
      'Narración de la puntuación (este libro)';

  @override
  String get narrateDashes => 'Narrar rayas';

  @override
  String get narrateColons => 'Narrar dos puntos';

  @override
  String get narrateParenthesesDescription =>
      'Decir «abre paréntesis» y «cierra paréntesis» alrededor del texto entre paréntesis.';

  @override
  String get settingsAdvancedSection => 'Avanzado';

  @override
  String get exportPerformanceDiagnostics =>
      'Exportar diagnósticos de rendimiento';

  @override
  String get exportPerformanceDiagnosticsDescription =>
      'Comparte observaciones locales y privadas de tiempo para soporte.';

  @override
  String get exportPerformanceDiagnosticsError =>
      'No se pudieron exportar los diagnósticos de rendimiento.';

  @override
  String get aboutSection => 'Acerca de';

  @override
  String get bundleIdentifierLabel => 'Identificador del paquete';

  @override
  String get platformLabel => 'Plataforma';

  @override
  String get readerPrefsFooter =>
      'Estas preferencias se aplican a todos los libros de tu biblioteca.';

  @override
  String nOfSteps(int n, int total) {
    return '$n de $total';
  }

  @override
  String get sortLastPlayed => 'Leídos o reproducidos recientemente';

  @override
  String get sortLastOpened => 'Último abierto';

  @override
  String get sortTitle => 'Título';

  @override
  String get sortDateAdded => 'Fecha de adición';

  @override
  String get libraryEmptyDesc =>
      'Toca + para importar un EPUB o PDF, o comparte uno desde otra app.';

  @override
  String get offlineReady => 'Sin conexión';

  @override
  String get cachingLabel => 'Cacheando';

  @override
  String get removeFromLibrary => 'Eliminar libro';

  @override
  String get chooseBackupFolder => 'Elegir carpeta de copias de seguridad';

  @override
  String get backUpNow => 'Hacer copia de seguridad ahora';

  @override
  String get desktopBackupSaved => 'Copia de seguridad guardada.';

  @override
  String get restoreFromBackup => 'Restaurar desde la copia de seguridad';

  @override
  String desktopRestoreDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count libros restaurados.',
      one: '1 libro restaurado.',
    );
    return '$_temp0';
  }

  @override
  String get desktopRestoreFailed =>
      'No se pudo restaurar la copia de seguridad. Elige un archivo de copia de EpubToMp3.';

  @override
  String get desktopBackupFailed =>
      'No se pudo guardar la copia de seguridad. Revisa la carpeta y los archivos de los libros.';

  @override
  String get libraryExcludeFromBackup => 'No incluir en la copia de seguridad';

  @override
  String get libraryIncludeInBackup => 'Incluir en la copia de seguridad';

  @override
  String get libraryBackupChangeFailed =>
      'No se pudo cambiar la opción de copia de seguridad de este libro.';

  @override
  String get libraryDownloadWholeBook => 'Descargar libro entero';

  @override
  String get readerMoreOptions => 'Más opciones del lector';

  @override
  String get conversionFailed => 'Falló la conversión';

  @override
  String get bookLanguageUncertain =>
      'No se pudo detectar el idioma del libro. Elige el idioma en Convertir e inténtalo de nuevo.';

  @override
  String get downloading => 'Descargando…';

  @override
  String get downloadComplete => 'Descarga completa';

  @override
  String chaptersConverted(int n, int total) {
    return '$n de $total capítulos';
  }

  @override
  String get drmFootnote =>
      'Los libros con DRM (ej: Google Play o Kindle) no se pueden abrir.';

  @override
  String get saveForOffline => 'Guardar';

  @override
  String get searchInBook => 'Buscar';

  @override
  String get noResults => 'Sin resultados';

  @override
  String get done => 'Listo';

  @override
  String get searchResultsCapped => 'Mostrando los primeros 100 resultados';

  @override
  String get libraryColumns => 'Columnas';

  @override
  String get bookLanguageTitle => 'Idioma del libro';

  @override
  String get bookLanguageAutomatic => 'Detección automática';

  @override
  String get bookLanguageHelp =>
      'Esta elección vale para este libro o fragmento. Elige Detección automática para quitar tu corrección.';

  @override
  String get bookLanguageInconclusive =>
      'No se pudo identificar el idioma tras analizar otros fragmentos. Elige el idioma de este libro o fragmento.';

  @override
  String get bookLanguageMenu => 'Idioma del libro';

  @override
  String get bookLanguageAnalyzing => 'Analizando el libro…';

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
    return 'También escrito en $languages';
  }

  @override
  String bookLanguageSummaryQuoted(String languages) {
    return 'Citas en $languages';
  }

  @override
  String bookLanguageConflict(String declared, String detected) {
    return 'El archivo dice $declared; el texto está en $detected.';
  }

  @override
  String get bookLanguageDetectedSection => 'En este libro';

  @override
  String get sortLibrary => 'Ordenar biblioteca';

  @override
  String get playbackPosition => 'Posición de reproducción';

  @override
  String get playbackSpeed => 'Velocidad de reproducción';

  @override
  String get playerPreviousChapter => 'Capítulo anterior';

  @override
  String get playerNextChapter => 'Capítulo siguiente';

  @override
  String get sleepTimer => 'Temporizador de sueño';

  @override
  String get sleepTimerOff => 'Apagado';

  @override
  String sleepTimerMinutes(int minutes) {
    return '$minutes minutos';
  }

  @override
  String get sleepTimerHour => '1 hora';

  @override
  String get albumArt => 'Portada del álbum';

  @override
  String get closePlayer => 'Cerrar reproductor';

  @override
  String get tableOfContents => 'Contenido';

  @override
  String get allFilter => 'Todos los libros';

  @override
  String get searchLibrary => 'Buscar en la biblioteca';

  @override
  String get addNoteHint => 'Agregar nota…';

  @override
  String get save => 'Guardar';

  @override
  String get addBookmark => 'Agregar marcador';

  @override
  String get bookmarkAdded => 'Marcador agregado';

  @override
  String get sizeLabel => 'Tamaño';

  @override
  String get noContentAvailable => 'Sin contenido disponible';

  @override
  String errorWithMessage(String message) {
    return 'Error: $message';
  }

  @override
  String get platformAndroid => 'Android';

  @override
  String get off => 'Apagado';

  @override
  String get ttsPrimaryNarration => 'Narración principal';

  @override
  String get ttsSecondaryNarration => 'Narración secundaria';

  @override
  String get ttsFaberOffline => 'Faber medium · Sin conexión';

  @override
  String get ttsAutomaticPiper => 'Piper · Idioma del libro';

  @override
  String get ttsDetectLanguage => 'Detectar según el libro';

  @override
  String get ttsEdgeOnline => 'Edge · En línea';

  @override
  String get ttsNoSecondary => 'Ninguna';

  @override
  String get ttsSystemOffline => 'Voz del sistema · Alternativa sin conexión';

  @override
  String get ttsUseRecommendedDefaults =>
      'Usar Piper según el idioma del libro con voz del sistema como alternativa';

  @override
  String get ttsAllowOnlineSecondary => 'Permitir respaldo en línea';

  @override
  String get ttsOnlineSecondaryDescription =>
      'Envía los fragmentos que fallen a Edge solo cuando esta opción esté activada. Edge usa un endpoint no oficial de Microsoft que puede dejar de funcionar; se aplican los términos de Microsoft.';

  @override
  String get ttsAutomaticSystemFallback =>
      'Voz del sistema como alternativa automática';

  @override
  String get ttsAutomaticSystemFallbackDescription =>
      'Si fallan las voces seleccionadas, intenta una voz instalada del sistema. Desactiva para usar solo las voces seleccionadas.';

  @override
  String get ttsFootnoteNarration => 'Leer las notas al pie en el texto';

  @override
  String get ttsFootnoteNarrationDescription =>
      'Cada nota se lee donde se cita, entre los avisos \"Nota al pie N\". Desactiva para omitir las notas.';

  @override
  String get ttsEngineSystem => 'Voz del sistema';

  @override
  String get ttsEnginePiper => 'Piper';

  @override
  String get ttsEngineEdge => 'Edge (en línea)';

  @override
  String get ttsVoiceBookLanguage => 'Idioma del libro';

  @override
  String get ttsVoiceSystem => 'Voz instalada en el sistema';

  @override
  String get ttsVoiceEdge => 'Voz en línea';

  @override
  String get ttsUsePreferences => 'Usar preferencias';

  @override
  String get ttsAllowJobSecondary =>
      'Permitir la voz secundaria configurada en esta conversión';

  @override
  String manualChapterProgress(int completed, int total) {
    return 'Capítulos: $completed de $total';
  }

  @override
  String manualPlayChapter(int number) {
    return 'Reproducir el capítulo $number';
  }

  @override
  String manualCurrentChapter(int number) {
    return 'Convirtiendo el capítulo $number';
  }

  @override
  String activeVoice(String name) {
    return 'Voz activa: $name';
  }

  @override
  String activeVoiceSystem(String name) {
    return 'Voz activa: $name (voz del sistema)';
  }

  @override
  String ttsActualVoices(String voices) {
    return 'Voz utilizada: $voices';
  }

  @override
  String get ttsSecondaryUsedNotice =>
      'Usando la voz secundaria. Se volverá a intentar la voz principal periódicamente.';

  @override
  String get platformVoiceNotice =>
      'Usando la voz del sistema en este fragmento.';

  @override
  String platformVoiceNoticeEngine(String engine) {
    return 'Usando la voz del sistema ($engine) en este fragmento.';
  }

  @override
  String get localAudioStorage => 'Audio descargado en el dispositivo';

  @override
  String get localAudioStorageHint =>
      'El audio descargado y escuchado se conserva hasta que lo elimines.';

  @override
  String get removeAudioTitle => '¿Eliminar el audio descargado?';

  @override
  String get removeAudioMessage =>
      'Se conservarán el libro, la posición de lectura y las anotaciones.';

  @override
  String get originalTypography => 'Tipografía original del libro';

  @override
  String get seekForwardInterval => 'Avanzar';

  @override
  String get seekBackwardInterval => 'Retroceder';

  @override
  String get remoteButtonModeTitle => 'Botones siguiente y anterior';

  @override
  String get remoteButtonModeDescription =>
      'Qué hacen los botones del coche, los auriculares y la pantalla de bloqueo.';

  @override
  String get remoteButtonModeChapter => 'Capítulo';

  @override
  String get remoteButtonModeSeconds => 'Saltar segundos';

  @override
  String get resumeRewindShort => 'Retroceder tras una pausa corta';

  @override
  String get resumeRewindLong => 'Retroceder tras una pausa larga';

  @override
  String get resumeRewindOff => 'Desactivado';

  @override
  String get resumeRewindFooter =>
      'Al reanudar un libro pausado menos de 5 minutos (breve), 5 minutos o más (corta) o 1 día o más (larga), retrocede este tiempo, nunca antes del inicio del capítulo. Una pausa breve no retrocede si te mueves a otro lugar. Cada libro guarda su propio momento de pausa y puede usar sus propios valores desde los ajustes del lector.';

  @override
  String get resumeRewindMicro => 'Retroceder tras una pausa breve';

  @override
  String readerResumeRewindDefault(String value) {
    return 'Usar predeterminado ($value)';
  }

  @override
  String fallbackChapterName(int number) {
    return 'Capítulo $number';
  }

  @override
  String get ttsManualModelUnavailable =>
      'No se pudo preparar este modelo de narración.';

  @override
  String get readerBookVoiceTitle => 'Voz para este libro';

  @override
  String get readerNarrationModel => 'Modelo de narración';

  @override
  String get readerFootnotes => 'Notas al pie';

  @override
  String get readerFootnotesEmpty => 'No hay notas al pie en este capítulo.';

  @override
  String get openReaderAtPlayback =>
      'Abrir el lector en la posición de reproducción';

  @override
  String get backToFollowing => 'Volver al seguimiento';

  @override
  String get goToNarratedPage => 'Ir a la lectura';

  @override
  String get readerAppearance => 'Ajustes de lectura';

  @override
  String get readerPlayFromHere => 'Reproducir desde aquí';

  @override
  String get pdfAudioUnavailable =>
      'El audio no está disponible para este texto.';

  @override
  String get errorPdfOcrRequired =>
      'Este PDF no tiene texto seleccionable en ninguna página (parece escaneado). No se puede narrar hasta que ese texto se reconozca (OCR).';

  @override
  String pdfPagesSkipped(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Omitimos $count páginas del PDF sin texto seleccionable (portada, imágenes o páginas en blanco). Narramos el resto del libro.',
      one: 'Omitimos 1 página del PDF sin texto seleccionable (portada, imagen o página en blanco). Narramos el resto del libro.',
    );
    return '$_temp0';
  }

  @override
  String get errorNoReadableText =>
      'No se pudo extraer texto legible de este libro.';

  @override
  String get errorEngineUnavailable =>
      'El conversor de voz no está disponible. Reinstala la app o inténtalo de nuevo.';

  @override
  String get errorModelMissing =>
      'El modelo de narración seleccionado no está instalado. Instálalo en Ajustes.';

  @override
  String get errorNoOfflineVoice =>
      'No hay ninguna voz sin conexión para el idioma de este libro en este dispositivo. Instala un modelo de voz en Ajustes o añade una voz del sistema sin conexión.';

  @override
  String get errorModelLanguage =>
      'Este modelo no admite el idioma de este libro. Elige un modelo compatible.';

  @override
  String get errorUnsupportedEngine =>
      'El motor de voz seleccionado no es compatible.';

  @override
  String get errorSpeechTimeout =>
      'La voz tardó demasiado en responder. Inténtalo de nuevo.';

  @override
  String get errorNetwork =>
      'No se pudo conectar. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get errorRateLimited =>
      'El servicio de voz está ocupado. Inténtalo de nuevo en un momento.';

  @override
  String get errorInputUnreadable =>
      'No se pudo leer este libro. El archivo puede estar dañado.';

  @override
  String get errorUnsupportedInput => 'Este tipo de archivo no es compatible.';

  @override
  String get errorConversionGeneric =>
      'No se pudo convertir el libro en audio. Inténtalo de nuevo. Los detalles técnicos están en los registros.';

  @override
  String get errorEdgeConsentRequired =>
      'Las voces en línea de Edge necesitan tu permiso. Activa «Permitir respaldo en línea» en Ajustes o elige una voz local e inténtalo de nuevo.';

  @override
  String get modelsTitle => 'Modelos';

  @override
  String get readerVoiceModels => 'Modelos de voz';

  @override
  String get modelsSubtitle => 'Elige la narración para cada idioma de libro';

  @override
  String get modelsLanguagesTitle => 'Idiomas';

  @override
  String get modelsSystemLanguages => 'Idiomas del sistema';

  @override
  String get modelsPopularLanguages => 'Más populares';

  @override
  String get modelsOtherLanguages => 'Todos los idiomas';

  @override
  String get modelsSystemSection => 'Sistema';

  @override
  String get modelsSystemVoice => 'Voz del sistema';

  @override
  String get modelsPiperSection => 'Piper (en este dispositivo)';

  @override
  String get modelsEdgeSection => 'Edge (en línea)';

  @override
  String get modelsVoiceForEachLanguage => 'Voz para cada idioma';

  @override
  String get modelsAllLanguages => 'Todos los idiomas';

  @override
  String get modelsNeedsVoice =>
      'Un libro de tu biblioteca necesita una voz para este idioma';

  @override
  String get modelsRootNoVoice => 'Ninguna voz instalada';

  @override
  String get modelsRootSystem => 'Sistema';

  @override
  String get modelLicenceUnknown => 'Licencia desconocida';

  @override
  String modelLicencePartial(String licence) {
    return 'Licencia del conjunto de datos $licence (evidencia parcial)';
  }

  @override
  String modelLicenceCreatorDeclared(String licence) {
    return 'Licencia del modelo $licence (declarada por el creador)';
  }

  @override
  String modelsSizeMb(int size) {
    return '$size MB';
  }

  @override
  String get modelsAutomatic => 'Automático';

  @override
  String get modelsAutomaticDesc =>
      'Usa el mejor modelo instalado para el libro';

  @override
  String get modelsLocalSection => 'En este dispositivo';

  @override
  String get modelsOnlineSection => 'En línea';

  @override
  String get modelsOnlineNeedsConsent =>
      'Activa «Permitir respaldo en línea» en Ajustes para usar voces en línea';

  @override
  String get voiceSampleTooltip => 'Escuchar muestra de voz';

  @override
  String get voiceSamplePreparing =>
      'Preparando una muestra breve con la voz instalada…';

  @override
  String get voiceSampleStop => 'Detener muestra';

  @override
  String get voiceSampleFailed => 'No se pudo reproducir la muestra.';

  @override
  String get modelsNotInstalled => 'Toca para descargar y usar';

  @override
  String get modelsEmpty => 'No hay modelos disponibles para este dispositivo';

  @override
  String get modelsLoadFailed => 'No se pudo cargar la lista de modelos';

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
    return 'Sin modelo de narración para $language';
  }

  @override
  String get modelsMissingBody =>
      'Instala un modelo de narración para este idioma e inténtalo de nuevo.';

  @override
  String get modelsMissingAction => 'Abrir Modelos';

  @override
  String bookLanguagesMissingModels(String languages) {
    return 'Este libro también tiene pasajes en $languages. No hay voz instalada para ellos, así que se leerán con la voz principal.';
  }

  @override
  String get convertChooseFile => 'Elegir EPUB o PDF';

  @override
  String get convertEngine => 'Motor';

  @override
  String get convertVoice => 'Voz';

  @override
  String get convertLanguage => 'Idioma';

  @override
  String get convertLanguageOptional =>
      'Código de idioma (p. ej. en, pt) — opcional';

  @override
  String get convertLanguagePortuguese => 'Portugués';

  @override
  String get convertLanguageEnglish => 'Inglés';

  @override
  String get convertLanguageSpanish => 'Español';

  @override
  String get convertChapterRange =>
      'Rango de capítulos (p. ej., 3-7) — opcional';

  @override
  String get convertChapterRangeHelp =>
      'Déjalo vacío para convertir todo el libro.';

  @override
  String get convertChapterPicker => 'Capítulos';

  @override
  String get convertChapterPickerAll => 'Todos los capítulos';

  @override
  String get convertChapterPickerRange => 'Intervalo';

  @override
  String get convertChapterPickerFrom => 'Desde';

  @override
  String get convertChapterPickerTo => 'Hasta';

  @override
  String get convertChapterPickerFromA11y => 'Primer capítulo';

  @override
  String get convertChapterPickerToA11y => 'Último capítulo';

  @override
  String get convertChapterPickerNoBook =>
      'Elige un libro para seleccionar sus capítulos.';

  @override
  String get convertOptions => 'Opciones';

  @override
  String get convertOptionsManagedLocally =>
      'Las opciones de portada y de procesamiento de audio las define el conversor local.';

  @override
  String get convertIncludeCover => 'Incluir portada';

  @override
  String get convertNormalizeAudio => 'Normalizar audio';

  @override
  String get convertClearCache => 'Limpiar caché antes de ejecutar';

  @override
  String get convertForceReprocess => 'Forzar reprocesamiento';

  @override
  String get convertStart => 'Iniciar conversión';

  @override
  String get convertHistory => 'Historial';

  @override
  String get convertAddToQueue => 'Añadir a la cola';

  @override
  String get convertQueueWaiting => 'En espera';

  @override
  String get convertQueuePaused => 'En pausa';

  @override
  String get convertQueueRunning => 'Convirtiendo';

  @override
  String get convertQueueDone => 'Completado';

  @override
  String get convertQueueFailed => 'Falló';

  @override
  String get convertQueueCancelled => 'Cancelado';

  @override
  String get convertQueuePause => 'Pausar';

  @override
  String get convertQueueResume => 'Reanudar';

  @override
  String get convertQueueReorder => 'Reordenar';

  @override
  String get tocDownloadAll => 'Descargar sin conexión';

  @override
  String get tocCancelDownloads => 'Cancelar descargas';

  @override
  String get tocRetryFailed => 'Reintentar capítulos fallidos';

  @override
  String get tocRemoveDownloads => 'Quitar descargas';

  @override
  String get tocRemoveDownloadsMessage =>
      'Se eliminarán todos los MP3 descargados de este libro.';

  @override
  String get tocDownloaded => 'descargado';

  @override
  String get tocAudioPreparing => 'Preparando audio';

  @override
  String get tocDownloadChapter => 'Descargar capítulo';

  @override
  String get tocRemoveDownload => 'Eliminar descarga';

  @override
  String tocRemoveDownloadMessage(String chapter) {
    return '¿Eliminar el MP3 descargado de \"$chapter\"? Podrás descargarlo de nuevo más tarde.';
  }

  @override
  String get tocDownloadFailed => 'Falló la descarga';

  @override
  String get tocAudioReady => 'Audio listo';

  @override
  String get tocAudioConverting => 'Convirtiendo audio';

  @override
  String get tocAudioFailed => 'Falló el audio';

  @override
  String get readerHighlight => 'Resaltar';

  @override
  String get readerAddNote => 'Agregar nota';

  @override
  String get readerRemoveHighlight => 'Eliminar resaltado';

  @override
  String get readerPassageLanguage => 'Idioma del pasaje';

  @override
  String libraryMetaProgress(int percent, int current, int total) {
    return '$percent% · cap. $current de $total';
  }

  @override
  String libraryMetaPageProgress(int percent, int current, int total) {
    return '$percent% · pág. $current de $total';
  }

  @override
  String get libraryMetaAudioNone => 'Sin convertir';

  @override
  String libraryMetaAudioPartial(int done, int total) {
    return 'Audio $done de $total';
  }

  @override
  String get libraryMetaAudioComplete => 'Audio completo';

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
    return 'Añadido $date';
  }

  @override
  String libraryMetaLastRead(String date) {
    return 'Leído $date';
  }

  @override
  String get silenceTrimLabel => 'Recorte de silencio';

  @override
  String get silenceTrimDescription =>
      'Pausas más cortas en el audio nuevo. El audio existente solo cambia al convertir de nuevo. Los títulos y finales de capítulo conservan sus pausas.';

  @override
  String get silenceTrimOff => 'Desactivado';

  @override
  String get silenceTrimLight => 'Suave';

  @override
  String get silenceTrimMedium => 'Medio';

  @override
  String get silenceTrimStrong => 'Fuerte';

  @override
  String get chapterRename => 'Renombrar capítulo';

  @override
  String get chapterRenameReset => 'Usar el nombre automático';

  @override
  String get chapterRenameSave => 'Guardar';

  @override
  String get resumeChoiceTitle => '¿Continuar desde dónde?';

  @override
  String resumeChoiceMessage(String reader, String audio, String time) {
    return 'Estás en el capítulo $reader. El audio se detuvo en el capítulo $audio ($time).';
  }

  @override
  String resumeChoiceFromHere(String reader) {
    return 'Escuchar desde aquí (capítulo $reader)';
  }

  @override
  String resumeChoiceBackToAudio(String audio, String time) {
    return 'Volver al audio (capítulo $audio, $time)';
  }

  @override
  String pdfResumeChoiceMessage(String reader, String audio, String time) {
    return 'Estás en la página $reader. El audio se detuvo en la página $audio ($time).';
  }

  @override
  String pdfResumeChoiceFromHere(String reader) {
    return 'Escuchar desde aquí (página $reader)';
  }

  @override
  String pdfResumeChoiceBackToAudio(String audio, String time) {
    return 'Volver al audio (página $audio, $time)';
  }

  @override
  String get manualAddToLibrary => 'Añadir a la biblioteca';

  @override
  String get manualAddedToLibrary => 'Añadido a la biblioteca con su audio.';

  @override
  String get manualExportAudio => 'Exportar audio';

  @override
  String get manualExportOneFile => 'Un archivo para todo el libro';

  @override
  String get manualExportPerChapter => 'Un archivo por capítulo (NN - título)';

  @override
  String get manualExportNeedsPiper =>
      'La exportación en MP3 necesita la voz Piper. Este audio no se narró con Piper.';

  @override
  String get manualExportChooseFolder => 'Elegir carpeta';

  @override
  String manualExportDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count archivos exportados.',
      one: '1 archivo exportado.',
    );
    return '$_temp0';
  }

  @override
  String get manualExportFailed => 'No se pudo exportar el audio.';

  @override
  String get readerLinkUnavailable =>
      'Este enlace no tiene destino en el libro.';

  @override
  String get readerLinkGoToPosition => 'Ir a la posición';

  @override
  String ocrRecognizingPage(int page, int total) {
    return 'Reconociendo texto: pág. $page de $total';
  }

  @override
  String get storageTotal => 'Total';

  @override
  String get noDownloadedBooks => 'No hay libros descargados';

  @override
  String get clearAllDownloads => 'Eliminar todas las descargas de libros';

  @override
  String get clearAllDownloadsConfirmTitle => '¿Eliminar todas las descargas?';

  @override
  String get clearAllDownloadsConfirmMessage =>
      'Se eliminarán todos los MP3 offline y cachés de audio generados de los capítulos.';

  @override
  String removeBookDownloadConfirmMessage(String title) {
    return 'El audio descargado de $title se eliminará de este dispositivo.';
  }

  @override
  String storageUnrecognizedAudioMessage(int count) {
    return 'Se conservó el audio que no se pudo identificar con seguridad. Carpetas conservadas: $count.';
  }

  @override
  String playerRemaining(String time) {
    return '$time restantes';
  }

  @override
  String get playerPreparingAudio => 'Preparando audio…';

  @override
  String get modelInstallPreparing => 'Preparando descarga';

  @override
  String modelInstallDownloading(int percent) {
    return 'Descargando · $percent%';
  }

  @override
  String modelInstallDownloadingDetail(int percent, String speed, String eta) {
    return 'Descargando · $percent% · $speed/s · faltan $eta';
  }

  @override
  String get modelInstallVerifying => 'Verificando descarga';

  @override
  String get modelInstallPublishing => 'Instalando modelo verificado';

  @override
  String get modelInstallCompleted => 'Instalación completada';

  @override
  String get modelInstallCancelled => 'Instalación cancelada';

  @override
  String get modelInstallFailed => 'Error de instalación';

  @override
  String modelRemoveConfirmTitle(String model) {
    return '¿Eliminar $model?';
  }

  @override
  String get modelRemoveConfirmMessage =>
      'Solo se eliminarán los archivos instalados de este modelo.';

  @override
  String get storageSection => 'Almacenamiento';

  @override
  String get storageUsage => 'Espacio usado';

  @override
  String get storageOfflineAudio => 'Audio descargado de audiolibros';

  @override
  String get storageTemporaryAudio => 'Audio temporal generado';

  @override
  String get storageFooter =>
      'La barra incluye MP3 offline y caché TTS generado. El límite predeterminado es 2 GB.';

  @override
  String get storageRefresh => 'Actualizar uso de almacenamiento';

  @override
  String get manageDownloads => 'Gestionar descargas de libros';

  @override
  String get manageDownloadsDescription =>
      'Consulta o elimina el audio descargado por libro';

  @override
  String get clearTemporaryAudio => 'Borrar audio temporal generado';

  @override
  String get clearTemporaryAudioConfirmTitle => '¿Borrar audio temporal?';

  @override
  String get clearTemporaryAudioConfirmMessage =>
      'Se eliminará el audio generado que no se descargó. El audio descargado de audiolibros permanecerá.';

  @override
  String get storageRemovalFailedTitle =>
      'No se pudo completar la eliminación del audio';

  @override
  String get storageRemovalFailedMessage =>
      'Es posible que algunos archivos ya se hayan eliminado. Comprueba el almacenamiento y los permisos e inténtalo de nuevo.';

  @override
  String get insufficientStorageTitle => 'Almacenamiento lleno';

  @override
  String get insufficientStorageMessage =>
      'No hay suficiente espacio libre para seguir creando audio. Gestiona las descargas de libros para liberar espacio; las descargas existentes permanecerán hasta que las elimines.';

  @override
  String playerEstimatedRemaining(String time) {
    return 'Aproximadamente $time restantes';
  }

  @override
  String playerChapterOf(int current, int total) {
    return 'Capítulo $current de $total';
  }

  @override
  String get playerDivergenceListen => 'Escuchar desde esta página';

  @override
  String playerDivergenceListenPage(int page) {
    return 'Escuchar desde esta página (p. $page)';
  }

  @override
  String get playerDivergenceReturn => 'Volver al audio';

  @override
  String get modelStateNotInspected => 'Estado no comprobado';

  @override
  String get modelStateNotInstallable => 'No instalable';

  @override
  String get modelStateNotInstalled => 'No instalado';

  @override
  String get modelStateCorrupted => 'Instalación dañada';

  @override
  String get modelStateUpdateRequired => 'Actualización necesaria';

  @override
  String get modelStateInstalled => 'Instalado';

  @override
  String get modelStateReady => 'Listo';

  @override
  String get modelStateUnavailable => 'Runtime no disponible';

  @override
  String get modelInstallDownloadFailed => 'Error de descarga';

  @override
  String get modelInstallVerificationFailed =>
      'No se pudo verificar el modelo descargado';

  @override
  String modelInstallInsufficientSpace(String required, String available) {
    return 'Espacio insuficiente: se requieren $required, hay $available disponibles';
  }

  @override
  String get modelInstallTermsRequired =>
      'Acepta los términos actuales del modelo antes de instalarlo.';

  @override
  String get modelTermsAcceptTitle => 'Aceptar los términos del modelo';

  @override
  String get modelTermsAccept => 'Aceptar términos';

  @override
  String get modelActionRevokeTerms => 'Revocar aceptación de términos';

  @override
  String get playbackFooter =>
      'Estos intervalos se aplican al minirreproductor, al reproductor completo y a los controles multimedia del sistema.';

  @override
  String get resumePlaybackOnOpenTitle =>
      'Reanudar la reproducción al abrir la app';

  @override
  String get resumePlaybackOnOpenDescription =>
      'Un libro detenido a la mitad sigue sonando desde donde lo dejaste al abrir la app.';

  @override
  String get settingsProjectOnGithub => 'Proyecto en GitHub';

  @override
  String get discoveryLanguageAll => 'Todos los idiomas';

  @override
  String get discoveryLanguagePt => 'Portugués';

  @override
  String get discoveryLanguageEn => 'Inglés';

  @override
  String get discoveryGutenbergRights =>
      'Project Gutenberg · Dominio público en EE. UU. Consulta los derechos de la edición en tu país.';

  @override
  String get discoveryWikisourceRights =>
      'Wikisource · Dominio público o licencia libre (CC BY-SA).';

  @override
  String get discoveryBrazilCatalog =>
      'Brasil · Consultar MEC Livros (abre el navegador)';

  @override
  String get discoveryMore => 'Más resultados';

  @override
  String get discoverySearching => 'Buscando en catálogos de libros…';

  @override
  String get discoverySearchFailed =>
      'Búsqueda no disponible. Inténtalo de nuevo.';

  @override
  String get discoverySearchTimedOut =>
      'El catálogo tarda en responder. Inténtalo de nuevo en un momento.';

  @override
  String get discoveryGutenbergUnavailable =>
      'La búsqueda de Project Gutenberg no está disponible. Se muestran las ediciones verificadas que coinciden con tu búsqueda.';

  @override
  String get keepScreenOnTitle => 'Mantener la pantalla encendida';

  @override
  String get keepScreenOnDescription =>
      'La pantalla no se apaga mientras un libro está abierto en el lector.';

  @override
  String get libraryChangeCover => 'Cambiar portada';

  @override
  String get coverTitle => 'Elegir portada';

  @override
  String get coverSearchHint => 'Título y autor';

  @override
  String get coverSearching => 'Buscando portadas…';

  @override
  String get coverEmpty =>
      'No se encontraron portadas. Prueba otra búsqueda o elige una imagen.';

  @override
  String get coverOffline =>
      'Parece que no hay conexión. Las portadas del libro y tus imágenes siguen disponibles.';

  @override
  String get coverUnavailable =>
      'No se encontraron portadas y algunas fuentes no respondieron. Inténtalo más tarde o elige una imagen.';

  @override
  String get coverRecommended => 'Recomendada';

  @override
  String get coverUse => 'Usar esta portada';

  @override
  String get coverChooseImage => 'Elegir imagen…';

  @override
  String get coverRestore => 'Portada original';

  @override
  String get coverFailed => 'No se pudo usar esa imagen.';

  @override
  String get coverFromBook => 'Del libro';

  @override
  String get coverYourImage => 'Tu imagen';
}
