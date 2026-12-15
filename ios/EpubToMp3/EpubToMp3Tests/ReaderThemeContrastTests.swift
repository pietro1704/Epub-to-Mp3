import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import EpubToMp3

/// Exercise production palettes rather than a separate table of sample colors.
final class ReaderThemeContrastTests: XCTestCase {
    func testFixedThemesUseOnePaletteOnEveryPlatform() {
        let expected: [(ReaderTheme, [Double], [Double])] = [
            (.sepia, [0.96, 0.91, 0.80], [0.22, 0.16, 0.10]),
            (.parchment, [0.90, 0.85, 0.72], [0.18, 0.14, 0.08]),
            (.paper, [0.98, 0.98, 0.95], [0.12, 0.12, 0.12]),
            (.black, [0, 0, 0], [1, 1, 1]),
        ]
        for (theme, background, foreground) in expected {
            #if canImport(UIKit)
            let colors = theme.previewColors
            #else
            let colors = theme.macOSColors
            #endif
            for (actual, wanted) in [(channels(colors.background, dark: false), background),
                                     (channels(colors.foreground, dark: false), foreground)] {
                XCTAssertEqual(actual.count, 3)
                for (a, w) in zip(actual, wanted) { XCTAssertEqual(a, w, accuracy: 0.01, "\(theme)") }
            }
        }
    }

    private func channels(_ color: PlatformColor, dark: Bool) -> [Double] {
        #if canImport(UIKit)
        let color = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [Double(r), Double(g), Double(b)]
        #else
        var rgb: NSColor?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            rgb = NSColor(cgColor: color.cgColor)?.usingColorSpace(.sRGB)
        }
        return [Double(rgb!.redComponent), Double(rgb!.greenComponent), Double(rgb!.blueComponent)]
        #endif
    }

    private func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    @MainActor
    func testActualNamedPalettesHaveReadableBodyContrastInBothHostAppearances() {
        let suite = "ReaderContrast-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        for theme in ReaderTheme.allCases where theme != .custom {
            settings.readerTheme = theme
            for dark in [false, true] {
                let colors = settings.readerColors
                let background = luminance(channels(colors.background, dark: dark))
                let foreground = luminance(channels(colors.foreground, dark: dark))
                let contrast = (max(background, foreground) + 0.05) / (min(background, foreground) + 0.05)
                XCTAssertGreaterThanOrEqual(contrast, 7, "\(theme.rawValue), host dark=\(dark)")
            }
        }
    }

    @MainActor
    func testLinkUsesNativeSemanticColorForChosenAppearance() {
        let suite = "ReaderLink-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        for theme in ReaderTheme.allCases {
            settings.readerTheme = theme
            for dark in [false, true] {
                let selectedDark = settings.readerPreferredColorScheme.map { $0 == .dark } ?? dark
                #if canImport(UIKit)
                let expected = UIColor.link
                #else
                let expected = NSColor.linkColor
                #endif
                let actual = channels(settings.readerColors.link, dark: dark)
                let native = channels(expected, dark: selectedDark)
                let background = channels(settings.readerColors.background, dark: dark)
                if WCAGContrast.ratio(
                    (native[0], native[1], native[2]), (background[0], background[1], background[2])) >= 4.5 {
                    XCTAssertEqual(actual, native, "\(theme.rawValue)")
                } else {
                    // CONTRAST-AUDIT: the system link only fails AA on some warm or custom backgrounds; there the
                    // same hue is darkened or lightened until it passes.
                    XCTAssertGreaterThanOrEqual(WCAGContrast.ratio((actual[0], actual[1], actual[2]),
                        (background[0], background[1], background[2])), 4.5, "\(theme.rawValue)")
                    XCTAssertGreaterThan(actual[2], actual[0], "\(theme.rawValue) keeps the blue hue")
                }
            }
        }
    }

    @MainActor
    func testCustomPaletteKeepsUserColorsAndInfersControlAppearance() {
        let suite = "ReaderCustom-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.readerTheme = .custom
        settings.readerCustomColors = (background: (0.1, 0.2, 0.3), foreground: (0.9, 0.8, 0.7))
        XCTAssertEqual(settings.readerPreferredColorScheme, .dark)
        for (actual, expected) in zip(channels(settings.readerColors.background, dark: false), [0.1, 0.2, 0.3]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        settings.readerCustomColors = (background: (1, 1, 1), foreground: (0, 0, 0))
        XCTAssertEqual(settings.readerPreferredColorScheme, .light)
    }
}
