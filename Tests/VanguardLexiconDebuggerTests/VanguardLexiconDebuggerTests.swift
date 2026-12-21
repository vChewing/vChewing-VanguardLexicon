// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Testing
@testable import VanguardLexiconDebugger
import Yukuaki

// MARK: - Fixture

private enum Fixture {
  /// 測資一律照產品端真能讀進來的格式書寫：首行 `#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER`、
  /// 次行 `VERSION\t2.0`、其餘標頭欄位以 TAB 分隔、且必須標 `TYPE\tTYPING`。
  /// 手寫測資若從寬，就會養出「驗證器讀得進來、產品讀不進來」的假合格。
  static let simple = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  ENTRY_COUNT\t3
  KEY_COUNT\t2
  DEFAULT_PROB_9\t-13
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-3\t八|巴\t八|巴
  @-4.5\t八\t八
  _NORM\t1000\t2
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄅㄚ\t0\t3
  ㄉㄧㄢˋ\t3\t0
  """

  static let escaped = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  KEY_COUNT\t2
  DEFAULT_PROB_9\t-13
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  >9\t中\\s文|空
  >9\t甲\\|乙
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄓㄨㄥ\t0\t1
  ㄐㄧㄚ\t1\t1
  """

  static let contextual = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  KEY_COUNT\t1
  DEFAULT_PROB_9\t-13
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-3\t到\t到
  到\t-2.5\t6\t我
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄉㄠˋ\t0\t2
  """

  /// trigram 測試用：型別 C 的第 4 欄是 escaped-pipe 編碼的前驗詞鏈（由舊至新）。
  static let trigram = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  KEY_COUNT\t1
  DEFAULT_PROB_9\t-13
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-3\t到\t到
  到\t-2.5\t6\t我
  到\t-2.2\t6\t我|你
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄉㄠˋ\t0\t3
  """

  /// 語系軌與候選池測試用：繁簡兩格分屬 CHS／CHT，另備非語系軌（nonKanji）與 CNS 各一列。
  ///
  /// `干` 只在簡體格、`幹` 只在繁體格、`〇` 是非語系軌（兩軌皆收）、`㐀` 是 CNS 補充
  /// （只有 CNS 模式才併入）、`干戈` 只在簡體格（用於驗「凡補 cht 必補 chs」）。
  static let laned = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  KEY_COUNT\t2
  DEFAULT_PROB_7\t-11
  DEFAULT_PROB_8\t-9.9
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  _NORM\t374388831.9686408\t2
  @-5.175\t干\t
  @-5.206\t\t幹
  >8\t〇
  >7\t㐀
  @-4\t干戈\t
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄍㄢˋ\t0\t5
  ㄍㄢˋ-ㄍㄜ\t5\t1
  """

  /// 繁簡對位詞條共用同一 `@` 行、同分之情境（真詞庫的「事關重大／事关重大」即此形）。
  ///
  /// 產品之 typing 查詢只取本軌那一格，故繁中軌必須拿到繁體那一條——這也是驗證器不得
  /// 把兩軌並列的迴歸案例。
  static let mirrored = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  KEY_COUNT\t5
  DEFAULT_PROB_8\t-13
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-3\t是\t是
  @-3\t关\t關
  @-3\t重\t重
  @-3\t大\t大
  @-9.031\t事关重大\t事關重大
  _NORM\t374349926.64665097\t2
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄕˋ\t0\t1
  ㄍㄨㄢ\t1\t1
  ㄓㄨㄥˋ\t2\t1
  ㄉㄚˋ\t3\t1
  ㄕˋ-ㄍㄨㄢ-ㄓㄨㄥˋ-ㄉㄚˋ\t4\t1
  """

  /// `#NERFED` 之跨軌測試用：同一 `@` 行、兩側詞條共用該行機率（-114.514）。
  ///
  /// 另備兩個單音節之 nerf 詞條，使「唯一結果仍可出詞」得以在組句層驗證
  /// （兩字之組句路徑 -114.514 勝過逐字之 -229.028）。
  static let nerfed = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  KEY_COUNT\t3
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  _NORM\t374388831.9686408\t2
  @-114.514\t迤逦\t迆邐|迤邐
  @-114.514\t迤\t迤
  @-114.514\t邐\t邐
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄧˇ-ㄌㄧˇ\t1\t1
  ㄧˇ\t2\t1
  ㄌㄧˇ\t3\t1
  """

  static func write(_ contents: String, name: String) throws -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("YukuakiTests-\(name)-\(UUID().uuidString).txtMap")
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url
  }
}

// MARK: - DebuggerOptionsTests

@Suite("Debugger：參數解析")
struct DebuggerOptionsTests {
  @Test("基本參數")
  func parsesBasicArguments() throws {
    let options = try DebuggerOptions(arguments: [
      "--readingChain", "dian4-nao3", "--expected", "電腦", "--json", "--verbose", "--top", "5",
    ])
    #expect(options.readingChains == ["dian4-nao3"])
    #expect(options.expecteds == ["電腦"])
    #expect(options.wantsJSON)
    #expect(options.isVerbose)
    #expect(options.topPathCount == 5)
    #expect(options.usesPinyin)
  }

  @Test("等號形式與短旗標")
  func parsesInlineValues() throws {
    let options = try DebuggerOptions(arguments: [
      "--readingChain=ㄅㄚ-ㄅㄚ", "-e=八八", "-j", "-n", "2",
    ])
    #expect(options.readingChains == ["ㄅㄚ-ㄅㄚ"])
    #expect(options.expecteds == ["八八"])
    #expect(options.wantsJSON)
    #expect(options.topPathCount == 2)
    #expect(!options.usesPinyin)
  }

  @Test("可重複給定多個案例")
  func parsesRepeatedCases() throws {
    let options = try DebuggerOptions(arguments: [
      "-k", "bu2-yao4-zai4-zhe4-yang4", "-k", "bu2-yao4-zai4-zhe4-li3", "-e", "不要再這樣", "-e", "不要在這裡",
    ])
    #expect(options.readingChains == ["bu2-yao4-zai4-zhe4-yang4", "bu2-yao4-zai4-zhe4-li3"])
    #expect(options.expecteds == ["不要再這樣", "不要在這裡"])
  }

  @Test("未知參數會拋錯")
  func unknownArgumentThrows() {
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: ["--nonsense"])
    }
  }

  @Test("缺少參數值會拋錯")
  func missingValueThrows() {
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: ["--readingChain"])
    }
  }

  @Test("--separator 只接受單一字元")
  func separatorMustBeSingleCharacter() {
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: ["--separator", "ab"])
    }
  }

  @Test("--lang 認 BCP 47 標籤")
  func langAcceptsLanguageTags() throws {
    #expect(try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--lang", "zh-Hans"]).locale == .chs)
    #expect(try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--lang", "zh-Hant"]).locale == .cht)
    #expect(try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--lang", "ZH-hanT"]).locale == .cht)
  }

  @Test("--lang 拒收舊寫法")
  func langRejectsLegacyCodes() {
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--lang", "cht"])
    }
  }

  @Test("--help 會要求顯示說明")
  func helpFlag() throws {
    let options = try DebuggerOptions(arguments: ["--help"])
    #expect(options.showsHelp)
    #expect(DebuggerOptions.usage.contains("--readingChain"))
    #expect(DebuggerOptions.usage.contains("--expected"))
  }

  @Test("--rerankJSON 解析檔案路徑")
  func parsesRerankJSONPath() throws {
    let options = try DebuggerOptions(arguments: [
      "-k", "ㄅㄚ", "--rerankJSON", "out/rerank.jsonl",
    ])
    #expect(options.rerankJSONPath == "out/rerank.jsonl")
    #expect(DebuggerOptions.usage.contains("--rerankJSON"))
  }

  @Test("--rerankJSON 不可與批次驗證或 dumpKey 並用")
  func rejectsRerankJSONWithOtherModes() {
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: [
        "--verify", "backlog.tsv", "--corpus", "corpus.jsonl",
        "--rerankJSON", "out.jsonl",
      ])
    }
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: [
        "--dumpKey", "ㄅㄚ", "--rerankJSON", "out.jsonl",
      ])
    }
  }

  @Test("--context 需與 --rerankJSON 並用且可與案例逐案配對")
  func parsesRerankContext() throws {
    let options = try DebuggerOptions(arguments: [
      "-k", "ㄅㄚ", "--rerankJSON", "out.jsonl", "--context", "前文",
    ])
    #expect(options.rerankContexts == ["前文"])
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--context", "前文"])
    }
    let paired = try DebuggerOptions(arguments: [
      "-k", "ㄅㄚ", "-k", "ㄆㄚ", "--rerankJSON", "out.jsonl",
      "--context", "前文甲", "--context", "前文乙",
    ])
    #expect(paired.rerankContexts == ["前文甲", "前文乙"])
    #expect(throws: DebuggerError.self) {
      try DebuggerOptions(arguments: [
        "-k", "ㄅㄚ", "-k", "ㄆㄚ", "--rerankJSON", "out.jsonl",
        "--context", "前文甲", "--context", "前文乙", "--context", "前文丙",
      ])
    }
  }
}

// MARK: - ReadingChainResolverTests

@Suite("Debugger：讀音鏈解析")
struct ReadingChainResolverTests {
  @Test("注音鏈直接切分")
  func bopomofoChain() throws {
    let resolved = try ReadingChainResolver.resolve("ㄉㄧㄢˋ-ㄋㄠˇ", separator: nil)
    #expect(resolved.chain == ["ㄉㄧㄢˋ", "ㄋㄠˇ"])
    #expect(resolved.notation == "bopomofo")
  }

  @Test("漢語拼音鏈會轉成注音")
  func pinyinChain() throws {
    let resolved = try ReadingChainResolver.resolve("dian4-nao3-ai4-hao4-zhe3", separator: nil)
    #expect(resolved.chain == ["ㄉㄧㄢˋ", "ㄋㄠˇ", "ㄞˋ", "ㄏㄠˋ", "ㄓㄜˇ"])
    #expect(resolved.notation == "hanyu-pinyin")
  }

  @Test("空字串會拋錯")
  func emptyChainThrows() {
    #expect(throws: DebuggerError.self) {
      try ReadingChainResolver.resolve("   ", separator: nil)
    }
  }

  @Test("拼音缺聲調數字會拋錯")
  func pinyinWithoutToneThrows() {
    #expect(throws: DebuggerError.self) {
      try ReadingChainResolver.resolve("dian-nao3", separator: nil)
    }
  }
}

// MARK: - VanguardTextMapReaderTests

@Suite("Debugger：txtMap 讀取")
struct VanguardTextMapReaderTests {
  @Test("讀取基本區段與詞條")
  func readsBasicSections() throws {
    let url = try Fixture.write(Fixture.simple, name: "simple")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    #expect(reader.readingSeparator == "-")
    #expect(reader.norm == 1_000)
    #expect(reader.keyCount == 2)
    #expect(!reader.hasContextualEntries)
    let grams = reader.grams(forKeys: ["ㄅㄚ"])
    #expect(grams.count == 3)
    #expect(grams.map(\.current) == ["八", "巴", "八"])
    #expect(grams.map(\.probability) == [-3, -3, -4.5])
    #expect(reader.hasGrams(forKeys: ["ㄅㄚ"]))
    #expect(!reader.hasGrams(forKeys: ["ㄅㄛ"]))
    #expect(reader.grams(forKeys: ["ㄅㄛ"]).isEmpty)
  }

  @Test("倚天中文 DOS 字序單字可選併入，權重 -9.5 且不去重")
  func etenDosSupplement() throws {
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    KEY_COUNT\t1
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    @-5\t我\t我
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄨㄛˇ\t0\t1
    """
    let url = try Fixture.write(fixture, name: "eten-dos")
    defer { try? FileManager.default.removeItem(at: url) }
    let off = try VanguardTextMapReader(url: url, locale: .cht)
    #expect(off.grams(forKeys: ["ㄨㄛˇ"]).map(\.current) == ["我"])
    #expect(!off.hasGrams(forKeys: ["ㄅㄛ"]))
    let on = try VanguardTextMapReader(url: url, locale: .cht, isETenDOSEnabled: true)
    let grams = on.grams(forKeys: ["ㄨㄛˇ"])
    #expect(grams.map(\.current) == ["我", "我", "婐", "捰"])
    #expect(grams.map(\.probability) == [-5, -9.5, -9.5, -9.5])
    #expect(on.hasGrams(forKeys: ["ㄅㄛ"]))
    #expect(on.grams(forKeys: ["ㄅㄛ"]).allSatisfy { $0.probability == -9.5 })
  }

  @Test("跳脫字元會被還原")
  func decodesEscapes() throws {
    let url = try Fixture.write(Fixture.escaped, name: "escaped")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    let spaced = reader.grams(forKeys: ["ㄓㄨㄥ"])
    #expect(spaced.count == 2)
    #expect(Set(spaced.map(\.current)) == ["中 文", "空"])
    #expect(spaced.allSatisfy { $0.probability == -13 })
    let piped = reader.grams(forKeys: ["ㄐㄧㄚ"])
    #expect(piped.map(\.current) == ["甲|乙"])
  }

  @Test("轉義空格後緊接組合符仍可解析")
  func decodesEscapedSpaceBeforeCombiningMark() throws {
    // 真詞庫第 115,279 行顏文字 `(\s͒˃⌂˂\s͒)` 的 `\s` 之後緊接 U+0352 COMBINING FERMATA；
    // 逐 Character 迭代會把「s」與組合符併成單一字群，令合法跳脫被誤判為未知跳脫。
    let combining = "\u{0352}"
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    KEY_COUNT\t1
    DEFAULT_PROB_9\t-13
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    >9\t(\\s\(combining)˃⌂˂\\s\(combining)|甲
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄅㄚ\t0\t1
    """
    let url = try Fixture.write(fixture, name: "combining-after-escaped-space")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    let grams = reader.grams(forKeys: ["ㄅㄚ"])
    #expect(grams.map(\.current) == ["( \(combining)˃⌂˂ \(combining)", "甲"])
  }

  @Test("ZWJ emoji 可存在於 grouped cell、裸詞值與前文")
  func decodesZWJEmoji() throws {
    let emoji = "🙅‍♀️"
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    ENTRY_COUNT\t2
    KEY_COUNT\t2
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    @-3\t\(emoji)\t\(emoji)
    !\(emoji)\t6\t-2\t要\t-2.5\t\(emoji)
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄅㄚ\t0\t1
    ㄉㄠˋ\t1\t1
    """
    let url = try Fixture.write(fixture, name: "zwj-emoji")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    #expect(reader.grams(forKeys: ["ㄅㄚ"]).map(\.current) == [emoji])
    let contextual = reader.grams(forKeys: ["ㄉㄠˋ"])
    #expect(contextual.map(\.current) == [emoji, emoji])
    #expect(contextual.compactMap(\.previous) == ["要", emoji])
  }

  @Test("型別 C 裸詞值可使用三種行首標記")
  func decodesReservedMarkersInBareValues() throws {
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    ENTRY_COUNT\t3
    KEY_COUNT\t1
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    !詞\t-1\t6\t甲
    @詞\t-2\t6\t乙
    >詞\t-3\t6\t丙
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄅㄚ\t0\t3
    """
    let url = try Fixture.write(fixture, name: "reserved-marker-values")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    let grams = reader.grams(forKeys: ["ㄅㄚ"])
    #expect(grams.map(\.current) == ["!詞", "@詞", ">詞"])
    #expect(grams.compactMap(\.previous) == ["甲", "乙", "丙"])
  }

  @Test("含前文的詞條會被標記，且 previous 會被解出")
  func detectsContextualEntries() throws {
    let url = try Fixture.write(Fixture.contextual, name: "contextual")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    #expect(reader.hasContextualEntries)
    let grams = reader.grams(forKeys: ["ㄉㄠˋ"])
    #expect(grams.count == 2)
    let bigram = try #require(grams.first { !$0.isUnigram })
    #expect(bigram.previous == "我")
    #expect(bigram.probability == -2.5)
  }

  @Test("型別 C 的前驗詞鏈可承載 trigram")
  func readsTrigramContext() throws {
    let url = try Fixture.write(Fixture.trigram, name: "trigram")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    let grams = reader.grams(forKeys: ["ㄉㄠˋ"])
    #expect(grams.count == 3)
    let bigram = try #require(grams.first { $0.isBigram })
    #expect(bigram.previous == "我")
    #expect(bigram.anterior == nil)
    let trigram = try #require(grams.first { $0.isTrigram })
    #expect(trigram.previous == "你")
    #expect(trigram.anterior == "我")
    #expect(trigram.probability == -2.2)
  }

  @Test("前文詞條會改變組句：在／再 由前文「要」決定")
  func bigramFlipsAssembly() throws {
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    KEY_COUNT\t3
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    @-5.128\t不\t不
    @-5.048\t要\t要
    @-5.009\t在\t在
    再\t-3.405\t6\t要
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄅㄨˋ\t0\t1
    ㄧㄠˋ\t1\t1
    ㄗㄞˋ\t2\t2
    """
    let url = try Fixture.write(fixture, name: "zai")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    let assembler = Yukuaki.Assembler(
      gramQuerier: { reader.grams(forKeys: $0.representativeKeys) },
      gramAvailabilityChecker: { reader.hasGrams(forKeys: $0) },
      config: Yukuaki.Config(maxSegLength: 6)
    )
    try assembler.insertKeys(["ㄅㄨˋ", "ㄧㄠˋ", "ㄗㄞˋ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let outcome = assembler.assembleWithScore()
    #expect(outcome.path.joinedSentence == "不要再")
    let contextual = try #require(outcome.path.first { $0.value == "再" })
    #expect(contextual.gram.previous == "要")
  }

  @Test("移除前文詞條後，同一條讀音鏈改選「在」")
  func withoutContextTheUnigramWins() throws {
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    KEY_COUNT\t3
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    @-5.128\t不\t不
    @-5.048\t要\t要
    @-5.009\t在\t在
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄅㄨˋ\t0\t1
    ㄧㄠˋ\t1\t1
    ㄗㄞˋ\t2\t1
    """
    let url = try Fixture.write(fixture, name: "zai-plain")
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try VanguardTextMapReader(url: url)
    let assembler = Yukuaki.Assembler(
      gramQuerier: { reader.grams(forKeys: $0.representativeKeys) },
      gramAvailabilityChecker: { reader.hasGrams(forKeys: $0) },
      config: Yukuaki.Config(maxSegLength: 6)
    )
    try assembler.insertKeys(["ㄅㄨˋ", "ㄧㄠˋ", "ㄗㄞˋ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let outcome = assembler.assembleWithScore()
    #expect(outcome.path.joinedSentence == "不要在")
  }

  @Test("標頭格式從嚴：缺 HEADER 標記、空白分隔或未標 TYPE 一律拒收")
  func rejectsNonProductHeader() throws {
    let cases = [
      // 缺 HEADER 標記（VERSION 跑到第一行）。
      """
      VERSION\t2.0
      TYPE\tTYPING
      #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
      #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
      """,
      // 空白分隔：產品的 `parseTextMap` 只認 TAB。
      """
      #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
      VERSION 2.0
      TYPE\tTYPING
      #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
      #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
      """,
      // 缺 TYPE 行。
      """
      #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
      VERSION\t2.0
      READING_SEPARATOR\t-
      #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
      #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
      """,
    ]
    for (index, contents) in cases.enumerated() {
      let url = try Fixture.write(contents, name: "header-\(index)")
      defer { try? FileManager.default.removeItem(at: url) }
      #expect(throws: DebuggerError.self) {
        try VanguardTextMapReader(url: url)
      }
    }
  }

  @Test("缺少區段標記時拋錯")
  func malformedFileThrows() throws {
    let url = try Fixture.write("VERSION 1.1\nKEY_COUNT 0\n", name: "malformed")
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(throws: DebuggerError.self) {
      try VanguardTextMapReader(url: url)
    }
  }

  @Test("型別 D 與 C 展開等價，且組句選用正確前文")
  func typeDMatchesCAndAssembly() throws {
    func fixture(_ lines: String, zaiCount: Int) -> String {
      """
      #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
      VERSION\t2.0
      TYPE\tTYPING
      READING_SEPARATOR\t-
      KEY_COUNT\t3
      #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
      @-5.128\t不\t不
      @-5.048\t要\t要
      @-5.009\t在\t在
      \(lines)
      #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
      ㄅㄨˋ\t0\t1
      ㄧㄠˋ\t1\t1
      ㄗㄞˋ\t2\t\(zaiCount)
      """
    }

    let cURL = try Fixture.write(
      fixture("再\t-3.405\t6\t要\n再\t-3.502\t6\t不|要", zaiCount: 3),
      name: "context-c"
    )
    let dURL = try Fixture.write(
      fixture("!再\t6\t-3.405\t要\t-3.502\t不|要", zaiCount: 2),
      name: "context-d"
    )
    defer {
      try? FileManager.default.removeItem(at: cURL)
      try? FileManager.default.removeItem(at: dURL)
    }
    let cReader = try VanguardTextMapReader(url: cURL)
    let dReader = try VanguardTextMapReader(url: dURL)

    func signatures(_ reader: VanguardTextMapReader) -> [String] {
      reader.grams(forKeys: ["ㄗㄞˋ"]).map {
        [$0.current, $0.previous ?? "nil", $0.anterior ?? "nil", $0.probability.description]
          .joined(separator: "|")
      }
    }
    #expect(signatures(cReader) == signatures(dReader))
    #expect(dReader.hasContextualEntries)

    let assembler = Yukuaki.Assembler(
      gramQuerier: { dReader.grams(forKeys: $0.representativeKeys) },
      gramAvailabilityChecker: { dReader.hasGrams(forKeys: $0) },
      config: Yukuaki.Config(maxSegLength: 6)
    )
    try assembler.insertKeys(["ㄅㄨˋ", "ㄧㄠˋ", "ㄗㄞˋ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let outcome = assembler.assembleWithScore()
    #expect(outcome.path.joinedSentence == "不要再")
    let contextual = try #require(outcome.path.first { $0.value == "再" })
    #expect(contextual.gram.previous == "要")
    #expect(contextual.gram.anterior == "不")
  }

  @Test("缺版本、非 2.0 與畸形 VALUES 都在載入時拋錯")
  func strictValidationRejectsMalformedFiles() throws {
    func textMap(version: String?, valueLine: String) -> String {
      var lines = ["#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER"]
      if let version { lines.append(version) }
      lines.append("TYPE\tTYPING")
      lines.append("READING_SEPARATOR\t-")
      lines.append("KEY_COUNT\t0")
      lines.append("#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES")
      lines.append(valueLine)
      lines.append("#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP")
      return lines.joined(separator: "\n")
    }

    let d17 = "!再\t6\t" + (0 ..< 17).map { "-1\tP\($0)" }.joined(separator: "\t")
    let cases = [
      textMap(version: nil, valueLine: "再\t-1\t6"),
      textMap(version: "VERSION\t2.1", valueLine: "再\t-1\t6"),
      textMap(version: "VERSION\t2.0", valueLine: "!再\t6\t-1\t要\t-2"),
      textMap(version: "VERSION\t2.0", valueLine: d17),
      textMap(version: "VERSION\t2.0", valueLine: "再\t-1\t6\t甲|乙|丙"),
      textMap(version: "VERSION\t2.0", valueLine: "再\t-1\t6\t要\\q"),
      textMap(version: "VERSION\t2.0", valueLine: "再\tnan\t6\t要"),
      textMap(version: "VERSION\t2.0", valueLine: "再\t-1\t6\t要\textra"),
      textMap(version: "VERSION\t2.0", valueLine: "@-1\t甲\t乙\textra"),
      textMap(version: "VERSION\t2.0", valueLine: ">6\t甲\textra"),
      textMap(version: "VERSION\t2.0", valueLine: "再\t-1\t6\t"),
      textMap(version: "VERSION\t2.0", valueLine: "再\t-1\t6\t甲||乙"),
    ]
    for (index, contents) in cases.enumerated() {
      let url = try Fixture.write(contents, name: "strict-\(index)")
      defer { try? FileManager.default.removeItem(at: url) }
      #expect(throws: DebuggerError.self) {
        try VanguardTextMapReader(url: url)
      }
    }
  }
}

// MARK: - TextMapLocatorTests

@Suite("Debugger：詞庫定位")
struct TextMapLocatorTests {
  @Test("明確指定的路徑不存在時拋錯")
  func explicitMissingPathThrows() {
    #expect(throws: DebuggerError.self) {
      try TextMapLocator.locate(override: "/nonexistent/path/VanguardFactoryDict4Typing.txtMap")
    }
  }

  @Test("明確指定的路徑存在時直接採用")
  func explicitExistingPathIsUsed() throws {
    let url = try Fixture.write(Fixture.simple, name: "locator")
    defer { try? FileManager.default.removeItem(at: url) }
    let located = try TextMapLocator.locate(override: url.path)
    #expect(located.path == url.standardizedFileURL.path)
  }
}

// MARK: - DebuggerRunnerTests

@Suite("Debugger：離開碼語意")
struct DebuggerRunnerTests {
  // MARK: Internal

  @Test("未給 --expected 時恆為成功")
  func withoutExpectedIsSuccess() throws {
    #expect(try Self.run(["-k", "ㄉㄧㄢˋ-ㄋㄠˇ"]) == true)
  }

  @Test("期望結果命中也算成功")
  func matchedExpectationIsSuccess() throws {
    #expect(try Self.run(["-k", "ㄉㄧㄢˋ-ㄋㄠˇ", "-e", "電腦"]) == true)
  }

  @Test("期望結果未命中為失敗")
  func mismatchedExpectationFails() throws {
    #expect(try Self.run(["-k", "ㄉㄧㄢˋ-ㄋㄠˇ", "-e", "惦腦"]) == false)
  }

  // MARK: Private

  private static let competing = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  ENTRY_COUNT\t3
  KEY_COUNT\t2
  DEFAULT_PROB_9\t-13
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-3.3\t電\t電
  @-3.4\t惦\t惦
  @-1\t腦\t腦
  _NORM\t1000\t2
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄉㄧㄢˋ\t0\t2
  ㄋㄠˇ\t2\t1
  """

  private static func run(_ arguments: [String]) throws -> Bool {
    let url = try Fixture.write(competing, name: "exit-code")
    let options = try DebuggerOptions(arguments: arguments + ["-d", url.path])
    let reader = try VanguardTextMapReader(url: url, locale: .cht)
    return try DebuggerRunner(options: options, reader: reader).run()
  }
}

// MARK: - VanguardTextMapReaderLocaleTests

@Suite("詞庫：語系軌與候選池")
struct VanguardTextMapReaderLocaleTests {
  // MARK: Internal

  @Test("繁中軌只回本軌那一格；非語系軌照收")
  func chtLaneReturnsOwnCellOnly() throws {
    let reader = try makeReader(.cht)
    let grams = reader.grams(forKeys: ["ㄍㄢˋ"])
    #expect(Set(grams.map(\.current)) == ["幹", "〇"])
  }

  @Test("簡中軌只回本軌那一格；非語系軌照收")
  func chsLaneReturnsOwnCellOnly() throws {
    let reader = try makeReader(.chs)
    let grams = reader.grams(forKeys: ["ㄍㄢˋ"])
    #expect(Set(grams.map(\.current)) == ["干", "〇"])
  }

  @Test("`.both` 才是兩格聯集（僅供全量檢視用途）")
  func bothLaneReturnsUnion() throws {
    let reader = try makeReader(.both)
    #expect(Set(reader.grams(forKeys: ["ㄍㄢˋ"]).map(\.current)) == ["干", "幹", "〇"])
  }

  @Test("CNS 屬補充供給，預設不併入候選池")
  func cnsPoolIsOptIn() throws {
    let plain = try makeReader(.cht)
    #expect(!plain.grams(forKeys: ["ㄍㄢˋ"]).map(\.current).contains("㐀"))
    let enhanced = try makeReader(.cht, isCNSEnabled: true)
    #expect(enhanced.grams(forKeys: ["ㄍㄢˋ"]).map(\.current).contains("㐀"))
  }

  @Test("只在對面語系軌的詞條，本軌完全看不到（鏡像規則之根據）")
  func crossLaneOnlyWordIsInvisible() throws {
    #expect(try makeReader(.cht).grams(forKeys: ["ㄍㄢˋ-ㄍㄜ"]).isEmpty)
    #expect(try makeReader(.chs).grams(forKeys: ["ㄍㄢˋ-ㄍㄜ"]).map(\.current) == ["干戈"])
  }

  @Test("繁簡對位且同分之詞條不會互搶：各軌拿到各自那一條")
  func mirroredPairDoesNotCompete() throws {
    for (locale, expected) in [
      (VanguardTextMapReader.Locale.cht, "事關重大"),
      (VanguardTextMapReader.Locale.chs, "事关重大"),
    ] {
      let reader = try makeReader(locale, fixture: Fixture.mirrored, suffix: "mirrored")
      let keys = ["ㄕˋ", "ㄍㄨㄢ", "ㄓㄨㄥˋ", "ㄉㄚˋ"]
      #expect(reader.grams(forKeys: keys).map(\.current) == [expected])
      let assembler = Yukuaki.Assembler(
        gramQuerier: { [reader] keys in reader.grams(forKeys: keys.representativeKeys) },
        gramAvailabilityChecker: { [reader] keys in reader.hasGrams(forKeys: keys) },
        config: Yukuaki.Config(maxSegLength: 10)
      )
      try assembler.insertKeys(keys.map { Yukuaki.PossibleKey.singleKey($0) })
      #expect(assembler.assembleWithScore().path.joinedSentence == expected)
    }
  }

  @Test("`#NERFED` 之列的各軌詞條，權重即該行機率")
  func nerfWeightByOwnLane() throws {
    let chtGrams = try makeReader(.cht, fixture: Fixture.nerfed, suffix: "nerfed")
      .grams(forKeys: ["ㄧˇ-ㄌㄧˇ"])
    #expect(chtGrams.map(\.current) == ["迆邐", "迤邐"])
    let chsGrams = try makeReader(.chs, fixture: Fixture.nerfed, suffix: "nerfed")
      .grams(forKeys: ["ㄧˇ-ㄌㄧˇ"])
    #expect(chsGrams.map(\.current) == ["迤逦"])
    #expect((chtGrams + chsGrams).allSatisfy { $0.probability == -114.514 })
  }

  @Test("`#NERFED` 之鍵仍可組出一條：唯一結果不受影響")
  func nerfedOnlyKeyStillAssembles() throws {
    let reader = try makeReader(.cht, fixture: Fixture.nerfed, suffix: "nerfed-assemble")
    let assembler = Yukuaki.Assembler(
      gramQuerier: { [reader] keys in reader.grams(forKeys: keys.representativeKeys) },
      gramAvailabilityChecker: { [reader] keys in reader.hasGrams(forKeys: keys) },
      config: Yukuaki.Config(maxSegLength: 10)
    )
    try assembler.insertKeys(["ㄧˇ", "ㄌㄧˇ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let outcome = assembler.assembleWithScore()
    #expect(outcome.path.joinedSentence == "迆邐")
    #expect(outcome.score == -114.514)
  }

  @Test("正值機率一律翻負：與 makeFactoryUnigrams 同式")
  func positiveProbabilityIsNegated() throws {
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    KEY_COUNT\t1
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    @4.5\t甲\t甲
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄐㄧㄚ\t0\t1
    """
    let url = try Fixture.write(fixture, name: "positive-probability")
    defer { try? FileManager.default.removeItem(at: url) }
    let grams = try VanguardTextMapReader(url: url).grams(forKeys: ["ㄐㄧㄚ"])
    #expect(grams.map(\.probability) == [-4.5])
  }

  // MARK: Private

  private func makeReader(
    _ locale: VanguardTextMapReader.Locale,
    fixture: String = Fixture.laned,
    isCNSEnabled: Bool = false,
    suffix: String? = nil
  )
    throws -> VanguardTextMapReader {
    let name = "locale-\(locale.rawValue)-\(isCNSEnabled ? "cns" : "core")-\(suffix ?? "default")"
    let url = try Fixture.write(fixture, name: name)
    return try VanguardTextMapReader(url: url, locale: locale, isCNSEnabled: isCNSEnabled)
  }
}

// MARK: - VerifyRunnerTests

struct VerifyRunnerTests {
  // MARK: Internal

  @Test
  func parsesBacklogRows() throws {
    let url = try temporaryFile("""
    再\t5\tㄗㄞˋ\t不 要\t294
    # 註解不算
    大行星\t5557\tㄉㄚˋ ㄒㄧㄥˊ ㄒㄧㄥ\t八

    """)
    let rows = try VerifyRunner.loadBacklog(url)
    #expect(rows.count == 2)
    #expect(rows[0].value == "再")
    #expect(rows[0].context == ["不", "要"])
    #expect(rows[0].count == 5)
    #expect(rows[0].contextCount == 294)
    #expect(rows[1].reading == ["ㄉㄚˋ", "ㄒㄧㄥˊ", "ㄒㄧㄥ"])
    #expect(rows[1].contextCount == nil)
    try? FileManager.default.removeItem(at: url)
  }

  @Test
  func analyticProbabilityMatchesCollector() {
    // 與 P325 之測試值對齊：`再|要` 於 6528 個「要」的語料中出現 5 次 → −3.405。
    let value = VerifyRunner.analyticProbability(
      value: "再",
      countText: "5",
      denominator: 6_528
    )
    #expect(abs(value - -3.405) < 0.001)
  }

  // MARK: Private

  private func temporaryFile(_ content: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("verify-\(UUID().uuidString).tsv")
    try content.write(to: url, atomically: true, encoding: .utf8)
    return url
  }
}
