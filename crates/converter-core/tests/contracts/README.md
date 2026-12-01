# Shared contract cases

One JSON file per case: `{operation, input, expected}`. `input` and `expected`
are the JSON that crosses the FFI/WASM boundary. Synthetic text only.

Every client keeps one runner that loads these files and compares its result for
the operations it binds: Rust `tests/contracts.rs`, Flutter
`flutter_app/test/shared_contracts_test.dart`. A new parity bug becomes a case.

| operation | boundary |
| --- | --- |
| `pdfReadingMap` | `converter_pdf_reading_map_json_v1` |
| `chapterDownloads` | Rust only until FFI/WASM expose it |
