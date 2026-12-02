import 'package:flutter_app/l10n/app_localizations_en.dart';
import 'package:flutter_app/l10n/app_localizations_pt.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/services/conversion/model_install/model_install_models.dart';
import 'package:flutter_test/flutter_test.dart';

// iPhone settings.modelInstall.*: each install stage has its own text under the row.
ModelInstallEvent event(ModelInstallStage stage, {int done = 0, int total = 0}) => ModelInstallEvent(
      sequence: 1, modelId: 'm', stage: stage, bytesCompleted: done, bytesTotal: total);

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

  test('Portuguese follows the iPhone strings', () {
    expect(modelInstallStageLabel(AppLocalizationsPt(), event(ModelInstallStage.verifying)), 'Verificando download');
  });
}
