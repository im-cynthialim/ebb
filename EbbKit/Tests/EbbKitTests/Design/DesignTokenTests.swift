import CoreText
import Testing
@testable import EbbKit

@Suite("Design tokens")
struct DesignTokenTests {
  @Test func hexSplitsIntoChannels() {
    let grey = EbbRGB(0x252424)
    #expect(grey.red == Double(0x25) / 255)
    #expect(grey.green == Double(0x24) / 255)
    #expect(grey.blue == Double(0x24) / 255)
  }

  @Test func usesTheTwoGreys() {
    #expect(EbbPalette.light.ink == EbbRGB(0x252424))
    #expect(EbbPalette.light.ground == EbbRGB(0xF4F4F4))
    #expect(EbbPalette.dark.ink == EbbRGB(0xF4F4F4))
    #expect(EbbPalette.dark.ground == EbbRGB(0x252424))
  }

  @Test func neverPureBlackOrWhite() {
    for palette in [EbbPalette.light, .dark] {
      let colours = [palette.ground, palette.canvas, palette.ink, palette.secondary,
                     palette.muted, palette.hairline, palette.dotOff]
      for colour in colours {
        #expect(colour.hex != 0x000000)
        #expect(colour.hex != 0xFFFFFF)
      }
    }
  }

  @Test func invertingSwapsSchemes() {
    #expect(EbbPalette.light.inverted == .dark)
    #expect(EbbPalette.dark.inverted == .light)
  }
}

@Suite("Fonts")
struct FontTests {
  @Test func bundledPoppinsWeightsLoad() {
    EbbFonts.register()
    for weight in EbbWeight.allCases {
      let font = CTFontCreateWithName(weight.rawValue as CFString, 12, nil)
      #expect(CTFontCopyPostScriptName(font) as String == weight.rawValue)
    }
  }
}
