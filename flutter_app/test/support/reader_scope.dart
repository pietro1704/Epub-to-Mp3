import 'package:flutter/widgets.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The provider scope every reader needs for its top bar.
Widget readerScope(SharedPreferences prefs, Widget app) => ProviderScope(
  overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
  child: app,
);
