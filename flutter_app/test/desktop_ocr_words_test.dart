import 'dart:convert';
import 'dart:io';

import 'package:flutter_app/services/conversion/linux_page_ocr.dart';
import 'package:flutter_app/services/conversion/windows_page_ocr.dart';
import 'package:flutter_test/flutter_test.dart';

const _text = 'Farol novo\nfarol';
const _expected = [
  {'start': 0, 'length': 5, 'x': 0.1, 'y': 0.8, 'width': 0.2, 'height': 0.1},
  {'start': 11, 'length': 5, 'x': 0.1, 'y': 0.6, 'width': 0.2, 'height': 0.1},
];

void main() {
  test('Linux reads the word boxes along with the text', () async {
    final ocr = LinuxPageOcr(
      run: (exe, args) async {
        if (args.contains('--list-langs')) {
          return ProcessResult(0, 0, 'List\npor\n', '');
        }
        if (exe == 'pdftoppm') return ProcessResult(0, 0, '', '');
        final base = args[1];
        File('$base.txt').writeAsStringSync('$_text\n\f');
        File('$base.tsv').writeAsStringSync(
          'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
          '1\t1\t0\t0\t0\t0\t0\t0\t1000\t2000\t-1\t\n'
          '5\t1\t1\t1\t1\t1\t100\t200\t200\t200\t96\tFarol\n'
          '5\t1\t1\t1\t2\t1\t100\t600\t200\t200\t95\tfarol\n',
        );
        return ProcessResult(0, 0, '', '');
      },
    );
    final read = await ocr.recognizeWords('/books/scan.pdf', 1);
    expect(read!.text, _text);
    expect(jsonDecode(read.words), _expected);
  });

  test('Windows reads the word boxes along with the text', () async {
    final ocr = WindowsPageOcr(
      run: (exe, args) async => ProcessResult(
        0,
        0,
        jsonEncode({
          'text': _text,
          'width': 1000,
          'height': 2000,
          'words': [
            {'t': 'Farol', 'x': 100, 'y': 200, 'w': 200, 'h': 200},
            {'t': 'farol', 'x': 100, 'y': 600, 'w': 200, 'h': 200},
          ],
        }),
        '',
      ),
    );
    final read = await ocr.recognizeWords('/books/scan.pdf', 1);
    expect(read!.text, _text);
    expect(jsonDecode(read.words), _expected);
  });
}
