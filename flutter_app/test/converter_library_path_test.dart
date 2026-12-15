import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String resolve(String platform, [Map<String, String> env = const {}]) =>
      resolveConverterLibraryPath(
        environment: env,
        platform: platform,
        executableDirectory: () => '/app',
      );

  test('each platform resolves its packaged library', () {
    expect(resolve('android'), 'libconverter_ffi.so');
    expect(resolve('linux'), '/app/lib/libconverter_ffi.so');
    expect(resolve('windows'), '/app/converter_ffi.dll');
    expect(resolve('macos'), 'libconverter_ffi.dylib');
  });

  test(
    'both configuration names override the packaged library, the newer first',
    () {
      for (final platform in ['android', 'linux', 'windows', 'macos']) {
        expect(
          resolve(platform, {'EPUBTOMP3_CONVERTER_FFI': '/old.so'}),
          '/old.so',
        );
        expect(
          resolve(platform, {
            'EPUB2MP3_CONVERTER_FFI': '/new.so',
            'EPUBTOMP3_CONVERTER_FFI': '/old.so',
          }),
          '/new.so',
        );
        expect(resolve(platform, {'EPUB2MP3_CONVERTER_FFI': ''}), isNot(''));
      }
    },
  );
}
