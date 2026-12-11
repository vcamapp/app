import Testing
import VCamTextDesign

@Suite
struct TextScriptTests {
    @Test
    func kanaMakesJapanese() {
        #expect(TextScript.dominant(in: "東京駅で待ち合わせ", preferredLanguages: ["zh-Hans"]) == .japanese)
    }

    @Test
    func hangulMakesKorean() {
        #expect(TextScript.dominant(in: "안녕하세요 VCam", preferredLanguages: ["en"]) == .korean)
    }

    @Test(arguments: [
        (["zh-Hant-TW", "ja"], TextScript.traditionalChinese),
        (["en", "zh-Hans-CN"], .simplifiedChinese),
        (["zh-HK"], .traditionalChinese),
        (["en", "ja-JP"], .japanese),
        (["en"], .japanese),
    ])
    func hanFollowsPreferredLanguages(languages: [String], expected: TextScript) {
        #expect(TextScript.dominant(in: "今天天氣很好", preferredLanguages: languages) == expected)
    }

    @Test(arguments: [
        ("Привет, VCam!", TextScript.cyrillic),
        ("Καλημέρα", .greek),
        ("สวัสดีครับ", .thai),
        ("مرحبا بكم", .arabic),
        ("שלום", .hebrew),
        ("नमस्ते", .devanagari),
        ("Xin chào 2026", .latin),
    ])
    func picksTheMostFrequentScript(text: String, expected: TextScript) {
        #expect(TextScript.dominant(in: text, preferredLanguages: ["en"]) == expected)
    }

    @Test
    func noLettersHasNoScript() {
        #expect(TextScript.dominant(in: "123 !? 🎉", preferredLanguages: ["ja"]) == nil)
    }

    @Test
    func europeanLettersOnly() {
        #expect(TextScript.europeanLetters(in: "Đà Nẵng 2026!")?.count == 6)
        #expect(TextScript.europeanLetters(in: "Привет Αθήνα") != nil)
        #expect(TextScript.europeanLetters(in: "ＶＣａｍ") == nil)
        #expect(TextScript.europeanLetters(in: "VCamカメラ") == nil)
        #expect(TextScript.europeanLetters(in: "123 🎉") == nil)
    }
}
