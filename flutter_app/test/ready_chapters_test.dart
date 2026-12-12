import 'package:flutter_app/features/conversion/ready_chapters.dart';
import 'package:flutter_test/flutter_test.dart';

const _log =
    '[Rust] unix_ms=1 state=running chapter=Some(0) completed=0 total=2 percent=1.0 x\n'
    '[Rust] chapter-completed {"chapterIndex":0,"chapterTitle":"One","audioPath":"/o/1.mp3"}\n'
    '[Rust] chapter-completed not json\n';

void main() {
  test('chapter-completed log lines become core events', () {
    expect(chapterEventsFromLog(_log), [
      {
        'kind': 'completed',
        'index': 0,
        'title': 'One',
        'audioPath': '/o/1.mp3',
      },
    ]);
  });

  test('playable chapters are the ones converter-core marks playable', () {
    Map<String, dynamic>? seen;
    final chapters = readyChaptersFromLog(_log, (request) {
      seen = request;
      return {
        'chapters': [
          {
            'index': 0,
            'title': 'One',
            'playable': true,
            'audioPath': '/o/1.mp3',
          },
          {'index': 1, 'title': 'Two', 'playable': false, 'audioPath': null},
        ],
      };
    });
    expect(seen!['status'], 'running');
    expect(chapters.map((c) => c.audioPath), ['/o/1.mp3']);
    expect(
      readyChaptersFromLog('', (_) => fail('no events, no call')),
      isEmpty,
    );
  });
}
