/// FFI signatures shared by the desktop converter libraries.
library;

import 'dart:ffi' as ffi;

import 'package:ffi/ffi.dart';

final class FfiNativeSession extends ffi.Opaque {}

typedef FfiOpenNative = ffi.Pointer<FfiNativeSession> Function(
  ffi.Pointer<Utf8>,
);
typedef FfiOpenDart = ffi.Pointer<FfiNativeSession> Function(ffi.Pointer<Utf8>);
typedef FfiMetadataNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<FfiNativeSession>,
);
typedef FfiMetadataDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<FfiNativeSession>,
);
typedef FfiFreeSessionNative = ffi.Void Function(ffi.Pointer<FfiNativeSession>);
typedef FfiFreeSessionDart = void Function(ffi.Pointer<FfiNativeSession>);
typedef FfiStringNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef FfiStringDart = void Function(ffi.Pointer<Utf8>);
typedef FfiLastErrorNative = ffi.Pointer<Utf8> Function();
typedef FfiLastErrorDart = ffi.Pointer<Utf8> Function();
typedef FfiOptionsValidateNative = ffi.Bool Function(ffi.Pointer<Utf8>);
typedef FfiOptionsValidateDart = bool Function(ffi.Pointer<Utf8>);

typedef FfiControlCreateNative = ffi.Pointer<ffi.Void> Function();
typedef FfiControlCreateDart = ffi.Pointer<ffi.Void> Function();
typedef FfiControlActionNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef FfiControlActionDart = void Function(ffi.Pointer<ffi.Void>);

typedef FfiControlChunkEnableNative = ffi.Bool Function(ffi.Pointer<ffi.Void>);
typedef FfiControlChunkEnableDart = bool Function(ffi.Pointer<ffi.Void>);
typedef FfiControlChunkTakeNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
);
typedef FfiControlChunkTakeDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
);
typedef FfiStreamingConvertNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<FfiNativeSession>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
);
typedef FfiStreamingConvertDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<FfiNativeSession>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  int,
  int,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
);

typedef FfiControlJsonNative = ffi.Bool Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef FfiControlJsonDart = bool Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
