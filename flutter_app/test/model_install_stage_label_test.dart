import 'package:flutter_app/l10n/app_localizations_en.dart';
import 'package:flutter_app/l10n/app_localizations_pt.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_models.dart';
import 'package:flutter_test/flutter_test.dart';

// iPhone settings.modelInstall.*: each install stage has its own text under the row.
ModelInstallEvent event(ModelInstallStage stage, {int done = 0, int total = 0, double? speed, double? eta}) => ModelInstallEvent(
      sequence: 1, modelId: 'm', stage: stage, bytesCompleted: done, bytesTotal: total, bytesPerSecond: speed, etaSeconds: eta);

void main() {
  final en = AppLocalizationsEn();
  test('each stage has the iPhone text, with a percentage while downloading', () {
    expect(modelInstallStageLabel(en, null), 'Preparing download');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.preflight)), 'Preparing download');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.downloading, done: 25, total: 100)), 'Downloading · 25%');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.verifying)), 'Verifying download');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.publishing)), 'Installing verified model');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.completed)), 'Installation completed');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.cancelled)), 'Installation cancelled');
    expect(modelInstallStageLabel(en, event(ModelInstallStage.failed)), 'Installation failed');
  });

  test('downloading shows the Rust-measured speed and time left like the iPhone', () {
    expect(
      modelInstallStageLabel(en, event(ModelInstallStage.downloading, done: 40, total: 100, speed: 2000000, eta: 75)),
      'Downloading · 40% · 2.0 MB/s · 1m 15s left',
    );
    expect(
      modelInstallStageLabel(AppLocalizationsPt(), event(ModelInstallStage.downloading, done: 40, total: 100, speed: 2000000, eta: 75)),
      'Baixando · 40% · 2.0 MB/s · faltam 1m 15s',
    );
    expect(
      modelInstallStageLabel(en, event(ModelInstallStage.downloading, done: 5, total: 100)),
      'Downloading · 5%',
    );
  });

  test('the event decodes speed and ETA from the Rust JSON', () {
    final e = ModelInstallEvent.fromJson({
      'stage': 'downloading', 'bytes_completed': 1, 'bytes_total': 2,
      'bytes_per_second': 3.5, 'eta_seconds': 4.5,
    });
    expect(e.bytesPerSecond, 3.5);
    expect(e.etaSeconds, 4.5);
  });

  test('Portuguese follows the iPhone strings', () {
    expect(modelInstallStageLabel(AppLocalizationsPt(), event(ModelInstallStage.verifying)), 'Verificando download');
  });
}
