import '../features/conversion/chapter_name_store.dart';
import '../models/book_punctuation.dart';
import '../models/book_voices.dart';
import '../models/book_language_corrections.dart';
import '../app/app_destination.dart';
export '../app/app_destination.dart';

import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:just_audio/just_audio.dart' show AudioPlayer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';
import '../models/language_model_choices.dart';
import '../models/reading_overrides.dart';
import '../models/tts_catalog.dart';
import '../models/tts_preferences.dart';
import '../features/playback/playback_narration_resolver.dart';
import '../features/playback/system_voice_languages.dart';
import '../features/playback/audio_player_service.dart';
import '../features/playback/background_audio_handler.dart';
import '../features/playback/now_playing_leaf.dart';
import '../features/conversion/converter_core_json.dart';
import '../features/playback/mpris_service.dart';
import '../features/library/storage/book_derived_data_remover.dart';
import '../features/library/storage/bookmark_store.dart';
import '../features/conversion/embedded_converter.dart';
import '../features/conversion/android_voice_audition.dart';
import '../features/conversion/desktop_embedded_converter.dart'
    show DesktopEmbeddedConverter;
import '../features/conversion/voice_audition.dart';
import '../features/library/storage/local_fulltext_cache.dart';
import '../features/conversion/local_conversion_job.dart';
import '../features/playback/playback_snapshot.dart';
import '../features/playback/playback_resume_persistence.dart';
import '../features/playback/resume_rewind.dart';
import '../features/playback/playback_speed_choice.dart';
import '../features/playback/background_pacing_controller.dart';
import '../features/library/storage/resume_store.dart';
import '../features/playback/sync_engine.dart';

part '../features/settings/settings_providers.dart';
part 'reader_providers.dart';
part 'playback_providers.dart';
part '../features/conversion/conversion_providers.dart';
