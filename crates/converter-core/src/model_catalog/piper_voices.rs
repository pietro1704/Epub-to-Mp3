//! Additional immutable Piper voices. Audit: docs/research/2026-10-26-piper-voice-audit/.
use super::*;

pub(super) const NATIVE_PLATFORMS: &[ModelPlatform] = &[
    ModelPlatform::Android,
    ModelPlatform::Ios,
    ModelPlatform::Macos,
    ModelPlatform::Linux,
    ModelPlatform::Windows,
];

pub(super) const CADU_MEDIUM: TtsModelDescriptor = TtsModelDescriptor {
    id: "pt_BR-cadu-medium",
    engine: "piper",
    languages: &["pt"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 1,
    download_bytes: 63_228_240,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/pt/pt_BR/cadu/medium/pt_BR-cadu-medium.onnx?download=true",
            sha256: "d5a662e3f606d5a49dd29ba9ce90c304ae45dd9543f8b0c773bcb0de282499de",
            bytes: 63_221_984,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/pt/pt_BR/cadu/medium/pt_BR-cadu-medium.onnx.json?download=true",
            sha256: "28c27ae86debf5e304176c5be533bbb3a483e456f42272eeb7dbfede48dae741",
            bytes: 6_256,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "Cadu",
            family_name: "Piper",
            quality: QualityTier::Medium,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "Cadu" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "pt-BR",
            frontend: Some("espeak-ng:pt-br"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("CC0-1.0"),
            category: LicenceCategory::Dataset,
            evidence_url: Some("https://huggingface.co/rhasspy/piper-voices/blob/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/pt/pt_BR/cadu/medium/MODEL_CARD"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::Partial,
        },
    },
};

pub(super) const JEFF_MEDIUM: TtsModelDescriptor = TtsModelDescriptor {
    id: "pt_BR-jeff-medium",
    engine: "piper",
    languages: &["pt"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 2,
    download_bytes: 63_228_240,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/pt/pt_BR/jeff/medium/pt_BR-jeff-medium.onnx?download=true",
            sha256: "82ddcdb01a0342f078bd89ce2815eda27185818d15e15f06fb9a72ac3bce94e1",
            bytes: 63_221_984,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/pt/pt_BR/jeff/medium/pt_BR-jeff-medium.onnx.json?download=true",
            sha256: "8dc6e33760a02bc217ae83f8a8ede973c08b0e46c240f48f7f9fb9f0dbe45e0b",
            bytes: 6_256,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "Jeff",
            family_name: "Piper",
            quality: QualityTier::Medium,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "Jeff" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "pt-BR",
            frontend: Some("espeak-ng:pt-br"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("CC0-1.0"),
            category: LicenceCategory::Dataset,
            evidence_url: Some("https://huggingface.co/rhasspy/piper-voices/blob/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/pt/pt_BR/jeff/medium/MODEL_CARD"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::Partial,
        },
    },
};

pub(super) const DAVEFX_MEDIUM: TtsModelDescriptor = TtsModelDescriptor {
    id: "es_ES-davefx-medium",
    engine: "piper",
    languages: &["es"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 1,
    download_bytes: 63_228_159,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/es/es_ES/davefx/medium/es_ES-davefx-medium.onnx?download=true",
            sha256: "d2c9224e122321aac3c33343957fff4d0f465226cb74c66b0f520ca3f8c0dd07",
            bytes: 63_221_984,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/es/es_ES/davefx/medium/es_ES-davefx-medium.onnx.json?download=true",
            sha256: "7d82d069eccca0f87963bd23c33166fe1ef6d24a6b231543931bfe692397f256",
            bytes: 6_175,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "Davefx",
            family_name: "Piper",
            quality: QualityTier::Medium,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "Davefx" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "es-ES",
            frontend: Some("espeak-ng:es"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("CC0-1.0"),
            category: LicenceCategory::Dataset,
            evidence_url: Some("https://huggingface.co/rhasspy/piper-voices/blob/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/es/es_ES/davefx/medium/MODEL_CARD"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::Partial,
        },
    },
};

pub(super) const LJSPEECH_MEDIUM: TtsModelDescriptor = TtsModelDescriptor {
    id: "en_US-ljspeech-medium",
    engine: "piper",
    languages: &["en"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 1,
    download_bytes: 63_536_351,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/en/en_US/ljspeech/medium/en_US-ljspeech-medium.onnx?download=true",
            sha256: "6f52a751e2349abe7a76735eb09dc1875298c77ea2342ffd2fef79ff81b87f22",
            bytes: 63_531_379,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/en/en_US/ljspeech/medium/en_US-ljspeech-medium.onnx.json?download=true",
            sha256: "141d612cc0a95ed7efc1ca936b845c2364967f2e9217c5dbfcf69fc4d6c65860",
            bytes: 4_972,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "LJ Speech",
            family_name: "Piper",
            quality: QualityTier::Medium,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "LJ Speech" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "en-US",
            frontend: Some("espeak-ng:en"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("LicenseRef-Public-Domain"),
            category: LicenceCategory::ModelWeights,
            evidence_url: Some("https://brycebeattie.com/files/tts/"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::CreatorDeclared,
        },
    },
};

pub(super) const LJSPEECH_HIGH: TtsModelDescriptor = TtsModelDescriptor {
    id: "en_US-ljspeech-high",
    engine: "piper",
    languages: &["en"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 4,
    download_bytes: 114_203_981,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/en/en_US/ljspeech/high/en_US-ljspeech-high.onnx?download=true",
            sha256: "5d4f08ba6a2a48c44592eed3ce56bf85e9de3dd4e20df90541ae68a8310c029a",
            bytes: 114_199_011,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/en/en_US/ljspeech/high/en_US-ljspeech-high.onnx.json?download=true",
            sha256: "7e1f4634af596d83cca997fb7a931ba80b70f8a316a2655ee69c55365e0ace14",
            bytes: 4_970,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "LJ Speech",
            family_name: "Piper",
            quality: QualityTier::High,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "LJ Speech" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "en-US",
            frontend: Some("espeak-ng:en"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("LicenseRef-Public-Domain"),
            category: LicenceCategory::ModelWeights,
            evidence_url: Some("https://brycebeattie.com/files/tts/"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::CreatorDeclared,
        },
    },
};

pub(super) const CORI_MEDIUM: TtsModelDescriptor = TtsModelDescriptor {
    id: "en_GB-cori-medium",
    engine: "piper",
    languages: &["en"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 2,
    download_bytes: 63_228_338,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/en/en_GB/cori/medium/en_GB-cori-medium.onnx?download=true",
            sha256: "2e0a55e140de672aa19b182602b407607bd2e6c35fc6020c0b1516053c02e995",
            bytes: 63_221_984,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/en/en_GB/cori/medium/en_GB-cori-medium.onnx.json?download=true",
            sha256: "7204f5ead17759278419129290e51ebb414f09f7ac6cd0e567532592956bbbac",
            bytes: 6_354,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "Cori",
            family_name: "Piper",
            quality: QualityTier::Medium,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "Cori" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "en-GB",
            frontend: Some("espeak-ng:en"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("CC-BY-4.0"),
            category: LicenceCategory::Dataset,
            evidence_url: Some("https://huggingface.co/rhasspy/piper-voices/blob/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/en/en_GB/cori/medium/MODEL_CARD"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::Partial,
        },
    },
};

pub(super) const KRISTIN_MEDIUM: TtsModelDescriptor = TtsModelDescriptor {
    id: "en_US-kristin-medium",
    engine: "piper",
    languages: &["en"],
    platforms: NATIVE_PLATFORMS,
    minimum_android_api: Some(28),
    default_rank: 3,
    download_bytes: 63_536_347,
    artifacts: &[
        TtsArtifactDescriptor {
            name: "model.onnx",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/en/en_US/kristin/medium/en_US-kristin-medium.onnx?download=true",
            sha256: "5849957f929cbf720c258f8458692d6103fff2f0e3d3b19c8259474bb06a18d4",
            bytes: 63_531_379,
        },
        TtsArtifactDescriptor {
            name: "model.onnx.json",
            url: "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/en/en_US/kristin/medium/en_US-kristin-medium.onnx.json?download=true",
            sha256: "5681426d4aead22195de70531eeeeddb46493cfaffc5764b2ea3db73428b651c",
            bytes: 4_968,
        },
    ],
    runtime_available: true,
    metadata: &ModelMetadata {
        presentation: ModelPresentationDescriptor {
            model_name: "Kristin",
            family_name: "Piper",
            quality: QualityTier::Medium,
            voice_choices: &[VoiceDescriptor { voice_id: None, name: "Kristin" }],
        },
        exact_languages: &[ExactLanguageDescriptor {
            tag: "en-US",
            frontend: Some("espeak-ng:en"),
            validation: LanguageValidation::ArtifactDeclared,
        }],
        licence: LicenceDescriptor {
            id: Some("LicenseRef-Public-Domain"),
            category: LicenceCategory::ModelWeights,
            evidence_url: Some("https://brycebeattie.com/files/tts/"),
            terms_fingerprint: None,
            requires_acceptance: false,
            validation: LicenceValidation::CreatorDeclared,
        },
    },
};
