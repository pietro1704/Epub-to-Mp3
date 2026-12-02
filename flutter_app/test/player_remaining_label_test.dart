import 'package:flutter_app/l10n/app_localizations_en.dart';
import 'package:flutter_app/l10n/app_localizations_pt.dart';
import 'package:flutter_app/views/full_player_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

// iPhone player.remaining / player.preparingAudio: the remaining time is announced, and a
// chapter whose audio has no duration yet says it is being prepared.
void main() {
  test('the remaining time is announced with its unit text', () {
    expect(playerRemainingLabel(AppLocalizationsEn(), durationSeconds: 120, formatted: '1:30'), '1:30 remaining');
    expect(playerRemainingLabel(AppLocalizationsPt(), durationSeconds: 120, formatted: '1:30'), '1:30 restantes');
  });

  test('without a duration yet the player says the audio is being prepared', () {
    expect(playerRemainingLabel(AppLocalizationsEn(), durationSeconds: 0, formatted: '0:00'), 'Preparing audio…');
    expect(playerRemainingLabel(AppLocalizationsPt(), durationSeconds: 0, formatted: '0:00'), 'Preparando áudio…');
  });
}
