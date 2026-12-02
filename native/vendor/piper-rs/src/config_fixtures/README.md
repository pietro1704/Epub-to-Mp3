# Piper configuration fixtures

JSON fixtures retain the complete parsed contents of the catalog's pinned Cadu
and Jeff configurations, serialized compactly for test readability. Both declare
one speaker and omit `speaker_id_map`. No model weights are included.

Source: `rhasspy/piper-voices`, revision
`c10ece1aade47bb51c153c893d14e5bf8e5b7117`, paths
`pt/pt_BR/{cadu,jeff}/medium/pt_BR-{cadu,jeff}-medium.onnx.json`.
Original downloaded configuration SHA-256:

- Cadu: `5fe03aa3d4901880554905b12075713cd552598c8a350455a1ec73f8b4e6be19`
- Jeff: `7bf8145b572b36806f5ce0f1d3322b6711975bc7d0473e8d36fced4a9ec0030d`

Catalog provenance and model license metadata remain in converter-core's model
catalog. Whitespace normalization changes fixture byte hashes but not JSON values.

`pt_BR-faber-medium-piper-1.5.json` is the Piper 1.5 Faber configuration from
revision `670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05`, path
`pt/pt_BR/faber/medium/pt_BR-faber-medium.onnx.json`, serialized compactly the
same way. It declares `vowel_clusters` and multi-codepoint phoneme ids.
Original downloaded configuration SHA-256:
`6b6801319e5a70aa4d75c63343515f55d1cd671ecd1ac511586bc16216812261`.
