// (c) 2021 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation

// MARK: - VCDataBuilder.Collector

extension VCDataBuilder {
  public actor Collector {
    // MARK: Lifecycle

    public init(
      isCHS: Bool? = nil,
      compatibleMode: Bool = false,
      cns: Bool = false
    ) throws {
      var languages: [Bool] = []
      if let isCHS {
        languages.append(isCHS)
      } else {
        languages = [true, false]
      }
      var norms: [Double] = []
      var temporaryNormShared: Double = 0
      var unigrams4NonKanji: [Unigram.Category: [String: Unigram.GramSet]] = [:]
      var reverseLookupTable: [String: Set<String>] = [:]
      var reverseLookupTable4NonKanji: [String: Set<String>] = [:]
      var reverseLookupTable4CNS: [String: Set<String>] = [:]
      var reverseLookupTable4GBEX: [String: Set<String>] = [:]
      var unigramsCHS: [Unigram.Category: [String: Unigram.GramSet]] = [:]
      var unigramsCHT: [Unigram.Category: [String: Unigram.GramSet]] = [:]
      var unigramsKanjiCHS: [Unigram.Category: [String: Unigram.GramSet]] = [:]
      var unigramsKanjiCHT: [Unigram.Category: [String: Unigram.GramSet]] = [:]
      var tableKanjiCNS: [String: Unigram.GramSet] = [:]
      var tableKanjiGBEX: [String: Unigram.GramSet] = [:]
      try Unigram.prepareRawUnigramsForNonKanjis(
        unigramTable: &unigrams4NonKanji,
        reverseLookupTable: &reverseLookupTable4NonKanji,
        compatibleMode: compatibleMode
      )
      try Unigram.prepareRawUnweightedUnigramsForCoreKanjis(
        isCHS: isCHS,
        norm: &temporaryNormShared,
        unigramTableCHS: &unigramsKanjiCHS,
        unigramTableCHT: &unigramsKanjiCHT,
        reverseLookupTable: &reverseLookupTable,
        compatibleMode: compatibleMode
      )
      try Unigram.prepareRawUnigramsForBPMFSymbols(
        isCHS: isCHS,
        unigramTableCHS: &unigramsKanjiCHS,
        unigramTableCHT: &unigramsKanjiCHT,
        reverseLookupTable: &reverseLookupTable4NonKanji,
        compatibleMode: compatibleMode
      )
      for isCHSLanguage in languages {
        var temporaryNorm: Double = 0
        var unigrams: [Unigram.Category: [String: Unigram.GramSet]] = [:]
        try Unigram.prepareRawUnweightedUnigramsForPhrases(
          isCHS: isCHSLanguage,
          norm: &temporaryNorm,
          unigramTable: &unigrams,
          compatibleMode: compatibleMode
        )
        _ = isCHSLanguage ? { unigramsCHS = unigrams }() : { unigramsCHT = unigrams }()
        norms.append(temporaryNorm)
      }
      // CNS 與 GBEX 的內容放在最後處理。兩者分表收錄（GBEX 為 GB18030-2022 擴充字，
      // 自 2026-09-05 起與 CNS11643 全字庫分開編號），暫且共用同一 cns 旗標開關。
      if cns {
        try Unigram.prepareRawUnweightedUnigramsForCNSKanjis(
          table: &tableKanjiCNS,
          reverseLookupTable: &reverseLookupTable4CNS
        )
        try Unigram.prepareRawUnweightedUnigramsForGBEXKanjis(
          table: &tableKanjiGBEX,
          reverseLookupTable: &reverseLookupTable4GBEX
        )
      }
      self.unigramsCHS = unigramsCHS
      self.unigramsCHT = unigramsCHT
      self.unigrams4NonKanji = unigrams4NonKanji
      self.reverseLookupTable = reverseLookupTable
      self.reverseLookupTable4NonKanji = reverseLookupTable4NonKanji
      self.reverseLookupTable4CNS = reverseLookupTable4CNS
      self.reverseLookupTable4GBEX = reverseLookupTable4GBEX
      let normValue = temporaryNormShared + (norms.max() ?? 0)
      self.norm = normValue
      self.ngrams = try Unigram.prepareRawNgramRecords(
        isCHS: isCHS,
        norm: normValue,
        contextCounts: [
          true: Unigram.makeCountTable([unigramsCHS, unigramsKanjiCHS, unigrams4NonKanji]),
          false: Unigram.makeCountTable([unigramsCHT, unigramsKanjiCHT, unigrams4NonKanji]),
        ],
        readingsTables: [
          true: Unigram.makeReadingTable([unigramsCHS, unigramsKanjiCHS, unigrams4NonKanji]),
          false: Unigram.makeReadingTable([unigramsCHT, unigramsKanjiCHT, unigrams4NonKanji]),
        ]
      )
      self.compatibleMode = compatibleMode
      self.unigramsKanjiCHS = unigramsKanjiCHS
      self.unigramsKanjiCHT = unigramsKanjiCHT
      self.tableKanjiCNS = tableKanjiCNS
      self.tableKanjiGBEX = tableKanjiGBEX
    }

    // MARK: Public

    public let tableKanjiCNS: [String: Unigram.GramSet]
    public let tableKanjiGBEX: [String: Unigram.GramSet]
    public let unigramsKanjiCHS: [Unigram.Category: [String: Unigram.GramSet]]
    public let unigramsKanjiCHT: [Unigram.Category: [String: Unigram.GramSet]]
    public let unigramsCHS: [Unigram.Category: [String: Unigram.GramSet]]
    public let unigramsCHT: [Unigram.Category: [String: Unigram.GramSet]]
    public let unigrams4NonKanji: [Unigram.Category: [String: Unigram.GramSet]]
    public let reverseLookupTable: [String: Set<String>]
    public let reverseLookupTable4NonKanji: [String: Set<String>]
    public let reverseLookupTable4CNS: [String: Set<String>]
    public let reverseLookupTable4GBEX: [String: Set<String>]
    public let norm: Double
    /// 所有 n-gram（帶前驗詞鏈）條目，已折算權重。
    public let ngrams: [VCDataBuilder.NgramRecord]
    public let compatibleMode: Bool
    public private(set) var weightPropagated: Bool = false
    public private(set) var exceptedChars: Set<String> = .init()
  }
}

extension VCDataBuilder.Collector {
  func getAllUnigrams(
    isCHS: Bool?,
    omitCNS: Bool = true,
    sorted: Bool = true
  )
    -> [VCDataBuilder.Unigram] {
    var grams = unigrams4NonKanji.values.flatMap {
      $0.values.flatMap { $0.map { $0 } }
    }
    switch isCHS {
    case .none:
      grams += unigramsKanjiCHS.values.flatMap {
        $0.values.flatMap { $0.map { $0 } }
      }
      grams += unigramsKanjiCHT.values.flatMap {
        $0.values.flatMap { $0.map { $0 } }
      }
      grams += unigramsCHS.values.flatMap {
        $0.values.flatMap { $0.map { $0 } }
      }
      grams += unigramsCHT.values.flatMap {
        $0.values.flatMap { $0.map { $0 } }
      }
    case let .some(isCHSVal):
      switch isCHSVal {
      case true:
        grams += unigramsKanjiCHS.values.flatMap {
          $0.values.flatMap { $0.map { $0 } }
        }
        grams += unigramsCHS.values.flatMap {
          $0.values.flatMap { $0.map { $0 } }
        }
      case false:
        grams += unigramsKanjiCHT.values.flatMap {
          $0.values.flatMap { $0.map { $0 } }
        }
        grams += unigramsCHT.values.flatMap {
          $0.values.flatMap { $0.map { $0 } }
        }
      }
    }
    if !omitCNS, !tableKanjiCNS.isEmpty {
      // 不用在此對 CNS 的內容做去重複的處理，序列化階段自會處理。
      grams += tableKanjiCNS.values.flatMap { $0.map { $0 } }
    }
    guard sorted else { return grams }
    // 讀音鍵之遊走碼（`asEncryptedBopomofoKeyChain`）原先在比較器內逐次折算：
    // 每次比較各算兩串，對六十萬筆即上千萬次字串組裝，
    // 佔健檢「籌集資料」階段絕大部分時間。
    // 改為先算定排序鍵（decorate-sort-undecorate）；比較語義與原比較器逐項相同。
    return grams
      .map { (encryptedKey: $0.key.asEncryptedBopomofoKeyChain, gram: $0) }
      .sorted { lhs, rhs in
        VCDataBuilder.Unigram.sortForSerialization(
          lhs.gram,
          rhs.gram,
          lhsEncryptedKey: lhs.encryptedKey,
          rhsEncryptedKey: rhs.encryptedKey
        )
      }
      .map(\.gram)
  }

  public func propagateWeights() async {
    NSLog(" - 通用: 正在計算權重。")
    await withTaskGroup(of: Void.self) { group in
      group.addTask { [self] in
        unigramsKanjiCHS.propagateWeights(norm: norm)
      }
      group.addTask { [self] in
        unigramsKanjiCHT.propagateWeights(norm: norm)
      }
      group.addTask { [self] in
        unigramsCHS.propagateWeights(norm: norm)
      }
      group.addTask { [self] in
        unigramsCHT.propagateWeights(norm: norm)
      }
      group.addTask { [self] in
        unigrams4NonKanji.propagateWeights(norm: norm)
      }
      await group.waitForAll()
      NSLog(" - 通用: 成功計算權重。")
    }
  }
}

extension [VCDataBuilder.Unigram.Category: [String: VCDataBuilder.Unigram.GramSet]] {
  public func propagateWeights(norm: Double) {
    values.forEach { subMap in
      subMap.values.forEach { unigramSet in
        unigramSet.forEach { unigram in
          unigram.weighten(norm: norm)
        }
      }
    }
  }
}

// MARK: - Extending Unigram APIs.

extension VCDataBuilder {
  /// 詞語資料列之旗標（`#` 起首之格）。目前只有 `#NERFED`。
  public enum PhraseFlag: String, CaseIterable, Sendable, Hashable {
    /// 懲戒詞條：頻次恆為 0、權重恆為 `Unigram.nerfedWeight`。
    case nerfed = "NERFED"

    // MARK: Lifecycle

    /// 自一格（含 `#` 前綴）解析；大小寫不拘，未知旗標回傳 `nil`。
    init?(cell: String) {
      guard cell.hasPrefix("#") else { return nil }
      self.init(rawValue: String(cell.dropFirst()).uppercased())
    }

    // MARK: Public

    /// 該旗標是否為 `#NERFED`。
    public var isNerfed: Bool { self == .nerfed }
  }

  /// 一列詞語資料之剖析結果（`詞語 頻次 讀音… [#旗標…]`）。
  public struct PhraseRow: Sendable, Hashable {
    public let value: String
    public let reading: String
    public let count: Int
    public let isNerfed: Bool
  }

  /// 詞語資料列剖析失敗之原因（供健檢彙報用）。
  public struct PhraseRowParseError: Error, Sendable, Hashable {
    public let reason: String
  }
}

extension VCDataBuilder.Unigram {
  /// 剖析一列詞語資料。
  ///
  /// 格式：`詞語 頻次 讀音…`，讀音每格一個音節、以 `-` 串接後即索引鍵。
  /// 自第一個 `#` 起首之格起，其後皆為旗標（如 `#NERFED`）；旗標之後不得再有讀音格。
  /// - Parameters:
  ///   - lineData: 已正規化（相容模式之標記已濾除）之單列資料。
  /// - Returns: 剖析結果；`nil` 代表該列不是有效資料列（詞語或讀音為空）。
  /// - Throws: `VCDataBuilder.PhraseRowParseError`——欄位不足、頻次非整數、未知旗標、
  ///   或讀音格落於旗標之後。
  public static func parsePhraseRow(_ lineData: String) throws -> VCDataBuilder.PhraseRow? {
    let components = lineData.components(separatedBy: " ")

    // 檢查最小欄位數量 (詞語, 頻次, 讀音)
    guard components.count >= 3 else {
      throw VCDataBuilder.PhraseRowParseError(
        reason: "Entry must have at least 3 fields: phrase, frequency, and pronunciation. Found \(components.count) field(s)."
      )
    }

    let phrase = components[0]

    // 檢查頻次欄位是否合理
    guard let occurrence = Int(components[1]) else {
      throw VCDataBuilder.PhraseRowParseError(
        reason: "Frequency field '\(components[1])' is not a valid integer. Expected format: 詞語 頻次 讀音串"
      )
    }

    var readingCells = [String]()
    var isNerfed = false
    var hasSeenFlag = false
    for cell in components.dropFirst(2) {
      if cell.first == "#" {
        hasSeenFlag = true
        guard let flag = VCDataBuilder.PhraseFlag(cell: cell) else {
          let knownFlags = VCDataBuilder.PhraseFlag.allCases.map { "#" + $0.rawValue }
            .joined(separator: "、")
          throw VCDataBuilder.PhraseRowParseError(
            reason: "Unknown flag '\(cell)'. Known flags: \(knownFlags)."
          )
        }
        if flag.isNerfed { isNerfed = true }
        continue
      }
      guard !hasSeenFlag else {
        throw VCDataBuilder.PhraseRowParseError(
          reason: "Reading cells must precede flags; found '\(cell)' after a flag."
        )
      }
      readingCells.append(cell)
    }

    // `#NERFED` 只適用於多字詞：單字詞條一律由 `char-kanji-core`（及 CNS／GBEX）供應，
    // 且那些列不吃旗標——於詞列標單字旗標，輕則被重複健檢擋下、重則看似生效而其實不然。
    guard !(isNerfed && phrase.count == 1) else {
      throw VCDataBuilder.PhraseRowParseError(
        reason: "`#NERFED` only applies to multi-character entries: single-character entries are supplied by char-kanji-core, whose rows take no flags. Adjust the frequency or remove the row instead."
      )
    }

    let phone = readingCells.joined(separator: "-")
    guard !phrase.isEmpty, !phone.isEmpty else { return nil }
    return VCDataBuilder.PhraseRow(
      value: phrase,
      reading: phone,
      count: isNerfed ? 0 : occurrence,
      isNerfed: isNerfed
    )
  }
}

extension VCDataBuilder.Unigram.Category {
  func regex4FileNameMatching4Phrases(isCHS: Bool) -> String? {
    let suffix = isCHS ? "chs" : "cht"
    return switch self {
    case .macv: "phrases-vchewing-\(suffix)"
    case .tabe: "phrases-tabe-\(suffix)"
    case .moe: "phrases-moe-\(suffix)"
    case .custom: #"phrases-custom-.*?"# + "\(suffix)"
    default: nil
    }
  }

  func urlsOfPhraseAssets(isCHS: Bool) throws -> [URL] {
    guard let regexStr = regex4FileNameMatching4Phrases(isCHS: isCHS) else { return [] }
    return try Bundle.module
      .findFiles(matching: regexStr, extension: "txt")
      .sorted {
        $0.absoluteString < $1.absoluteString
      }
  }
}

extension VCDataBuilder.Unigram {
  /// 準備用於預處理的 Regex。
  /// - Parameter compatibleMode: 低版本萬國碼相容模式。
  /// - Returns: Regex 陣列。
  static func preparedRegexPatterns(compatibleMode: Bool) -> [(
    NSRegularExpression,
    String
  )] {
    // 正規表達式
    var patterns: [(String, String)] = [
      // CJKWhiteSpace (\x{3000}) 轉 ASCII Space
      // NonBreakWhiteSpace (\x{A0}) 轉 ASCII Space
      // Tab 轉 ASCII Space
      // 統整連續空格為一個 ASCII 空格
      (#"( +|　+| +|\t+)+"#, " "),
      // 去除行尾行首空格
      (#"(^ | $)"#, ""),
      // CR & Form Feed 轉 LF，且去除重複行
      (#"(\f+|\r+|\n+)+"#, "\n"),
    ]

    if compatibleMode {
      // 以#開頭的行都淨空+去掉所有 macOS 特有的行
      patterns.append((#"^(#.*|.*?\s+#MACOS.*)$"#, ""))
      // 去除 WIN32 標記
      patterns.append((#" #WIN32"#, ""))
    } else {
      // 以#開頭的行都淨空+去掉所有 WIN32 特有的行
      patterns.append((#"^(#.*|.*?\s+#WIN32.*)$"#, ""))
      // 去除 macOS 標記
      patterns.append((#" #MACOS"#, ""))
    }

    let options: NSRegularExpression.Options = [.caseInsensitive, .anchorsMatchLines]

    return patterns.compactMap {
      let regex = try? NSRegularExpression(pattern: $0.0, options: options)
      guard let regex else { return nil }
      return (regex, $0.1)
    }
  }

  static func prepareRawUnigramsForNonKanjis(
    unigramTable: inout [Category: [String: GramSet]],
    reverseLookupTable: inout [String: Set<String>],
    compatibleMode: Bool = false
  ) throws {
    var strRAW = ""
    // 讀取內容
    do {
      let regexStrings = ["char-misc-nonkanji"]
      try regexStrings.forEach { regexStr in
        let fileURL = try Bundle.module.findFiles(matching: regexStr, extension: "txt").first
        guard let fileURL else {
          fatalError(" - Exception happened when getting raw core kanji data \(regexStr).")
        }
        strRAW += try String(contentsOf: fileURL, encoding: .utf8)
      }
    } catch {
      NSLog(" - Exception happened when reading raw core kanji data.")
      throw error
    }
    // 批次處理所有正規表達式
    for (regex, replacement) in Self.preparedRegexPatterns(compatibleMode: compatibleMode) {
      strRAW = regex.stringByReplacingMatches(
        in: strRAW,
        options: [],
        range: NSRange(location: 0, length: strRAW.utf16.count),
        withTemplate: replacement
      )
    }
    // 正式整理格式：
    var handledHashes = Set<Int>()
    strRAW.components(separatedBy: .newlines).forEach { lineData in
      guard !handledHashes.contains(lineData.hashValue) else { return }
      handledHashes.insert(lineData.hashValue)
      guard !lineData.isEmpty else { return }
      // 先完成某兩步需要分行處理才能完成的格式整理。
      let arrCells = lineData.components(separatedBy: " ").prefix(3)
      guard arrCells.count == 3 else { return }
      let phone = arrCells[2].description
      let phrase = arrCells[0].description
      let occurrence = Int(arrCells[1]) ?? 0
      // 廢掉空資料；之後無須再這樣處理。
      guard phrase.count * phone.count != 0 else { return }
      // 開始插入資料值。
      reverseLookupTable[phrase, default: []].insert(phone) // RevLookup
      let newUnigram = Self(
        key: phone, value: phrase, score: 0.0,
        count: occurrence, category: .misc
      )
      unigramTable[.misc, default: [:]][phone, default: []].insert(newUnigram)
    }
    NSLog(" - 通用: 成功生成非漢字語料辭典（權重待計算）。")
  }

  static func prepareRawUnigramsForBPMFSymbols(
    isCHS isCHSLanguage: Bool?,
    unigramTableCHS: inout [Category: [String: GramSet]],
    unigramTableCHT: inout [Category: [String: GramSet]],
    reverseLookupTable: inout [String: Set<String>],
    compatibleMode: Bool = false
  ) throws {
    var strRAW = ""
    // 讀取內容
    do {
      let regexStrings = ["char-misc-bpmf"]
      try regexStrings.forEach { regexStr in
        let fileURL = try Bundle.module.findFiles(matching: regexStr, extension: "txt").first
        guard let fileURL else {
          fatalError(" - Exception happened when getting raw core kanji data \(regexStr).")
        }
        strRAW += try String(contentsOf: fileURL, encoding: .utf8)
      }
    } catch {
      NSLog(" - Exception happened when reading raw core kanji data.")
      throw error
    }
    let i18n: String = {
      if let isCHSLanguage {
        return isCHSLanguage ? "簡體中文" : "繁體中文"
      }
      return "通用"
    }()
    // 批次處理所有正規表達式
    for (regex, replacement) in Self.preparedRegexPatterns(compatibleMode: compatibleMode) {
      strRAW = regex.stringByReplacingMatches(
        in: strRAW,
        options: [],
        range: NSRange(location: 0, length: strRAW.utf16.count),
        withTemplate: replacement
      )
    }
    // 正式整理格式：
    var handledHashes = Set<Int>()
    strRAW.components(separatedBy: .newlines).forEach { lineData in
      guard !handledHashes.contains(lineData.hashValue) else { return }
      handledHashes.insert(lineData.hashValue)
      guard !lineData.isEmpty else { return }
      // 先完成某兩步需要分行處理才能完成的格式整理。
      let arrCells = lineData.components(separatedBy: " ").prefix(3)
      guard arrCells.count == 3 else { return }
      let phone = arrCells[2].description
      let phrase = arrCells[0].description
      let occurrence = Int(arrCells[1]) ?? 0
      // 廢掉空資料；之後無須再這樣處理。
      guard phrase.count * phone.count != 0 else { return }
      // 開始插入資料值。
      let newUnigram = Self(
        key: phone, value: phrase, score: 0.0,
        count: occurrence, category: .bpmf
      )
      reverseLookupTable[phrase, default: []].insert(phone) // RevLookup
      switch isCHSLanguage {
      case false:
        unigramTableCHT[.bpmf, default: [:]][phone, default: []].insert(newUnigram)
      case true:
        unigramTableCHS[.bpmf, default: [:]][phone, default: []].insert(newUnigram)
      default:
        unigramTableCHT[.bpmf, default: [:]][phone, default: []].insert(newUnigram)
        unigramTableCHS[.bpmf, default: [:]][phone, default: []].insert(newUnigram)
      }
    }
    NSLog(" - \(i18n): 成功生成注音符號語料辭典（權重待計算）。")
  }

  static func prepareRawUnweightedUnigramsForPhrases(
    isCHS: Bool,
    norm: inout Double,
    unigramTable: inout [Category: [String: GramSet]],
    compatibleMode: Bool = false
  ) throws {
    let i18n: String = isCHS ? "簡體中文" : "繁體中文"

    // 讀取內容
    do {
      struct ReadingWordPair: Hashable, Sendable, Codable {
        let phrase: String
        let phone: String
      }

      var norms: [Double] = []
      var collectedErrors: [String] = []

      try Category.allCases.forEach { type in
        let urls = try type.urlsOfPhraseAssets(isCHS: isCHS)
        var currentNorm = 0.0
        // 用 Set 來儲存已處理的行，確保不會重複
        var processedPairs = Set<ReadingWordPair>()

        try urls.forEach { fileURL in
          var strRAW = try String(contentsOf: fileURL, encoding: .utf8)
          // 批次處理所有正規表達式
          for (regex, replacement) in Self.preparedRegexPatterns(compatibleMode: compatibleMode) {
            strRAW = regex.stringByReplacingMatches(
              in: strRAW,
              options: [],
              range: NSRange(location: 0, length: strRAW.utf16.count),
              withTemplate: replacement
            )
          }

          var handledHashes = Set<Int>()
          let lines = strRAW.components(separatedBy: .newlines)
          for lineData in lines {
            guard !handledHashes.contains(lineData.hashValue) else { continue }
            handledHashes.insert(lineData.hashValue)
            guard !lineData.isEmpty else { continue }

            // 逐列剖析：欄位不足、頻次非整數、未知旗標、讀音格落於旗標之後者一律記入錯誤。
            let row: VCDataBuilder.PhraseRow
            do {
              guard let parsedRow = try Self.parsePhraseRow(lineData) else { continue }
              row = parsedRow
            } catch let parseError as VCDataBuilder.PhraseRowParseError {
              let errorMsg = VCDataBuilder.Exception.invalidPhraseFormat(
                file: fileURL.lastPathComponent,
                line: lineData,
                reason: parseError.reason
              ).errorDescription ?? "Unknown error"
              collectedErrors.append(errorMsg)
              continue
            }

            let phrase = row.value
            let phone = row.reading

            // 使用 UnigramKey 進行去重檢查
            let key = ReadingWordPair(phrase: phrase, phone: phone)
            guard !processedPairs.contains(key) else { continue }
            processedPairs.insert(key)

            // 確保在目標類別中不存在相同的組合
            if let existingSet = unigramTable[type]?[phone] {
              guard !existingSet.contains(where: {
                $0.value == phrase && $0.key == phone
              }) else { continue }
            }

            // 建立 Unigram（`#NERFED` 列之頻次由 Unigram 強制歸零）
            let newUnigram = Self(
              key: phone,
              value: phrase,
              score: 0.0,
              count: row.count,
              category: type,
              isNerfed: row.isNerfed
            )

            unigramTable[type, default: [:]][phone, default: []].insert(newUnigram)
            if type != .custom {
              currentNorm += newUnigram.normDelta ?? 0
            }
          }
        }
        norms.append(currentNorm)
      }
      norm += norms.max() ?? 0

      // 如果有收集到錯誤，一次性拋出所有錯誤
      if !collectedErrors.isEmpty {
        throw VCDataBuilder.Exception.healthCheckException(collectedErrors)
      }
    } catch {
      if let localizedError = error as? LocalizedError,
         let description = localizedError.errorDescription {
        NSLog(" - Exception happened when reading raw phrases data.")
        NSLog("%@", description)
      } else {
        NSLog(" - Exception happened when reading raw phrases data.")
      }
      throw error
    }

    NSLog(" - \(i18n): 成功生成詞語語料辭典（權重待計算）。")
  }

  static func prepareRawUnweightedUnigramsForCoreKanjis(
    isCHS isCHSLanguage: Bool?,
    norm: inout Double,
    unigramTableCHS: inout [Category: [String: GramSet]],
    unigramTableCHT: inout [Category: [String: GramSet]],
    reverseLookupTable: inout [String: Set<String>],
    compatibleMode: Bool = false
  ) throws {
    var strRAW = ""
    // 讀取內容
    do {
      let regexStr = "char-kanji-core"
      let fileURL = try Bundle.module.findFiles(matching: regexStr, extension: "txt").first
      guard let fileURL else {
        fatalError(" - Exception happened when getting raw core kanji data \(regexStr).")
      }
      strRAW += try String(contentsOf: fileURL, encoding: .utf8)
    } catch {
      NSLog(" - Exception happened when reading raw core kanji data.")
      throw error
    }
    let i18n: String = {
      if let isCHSLanguage {
        return isCHSLanguage ? "簡體中文" : "繁體中文"
      }
      return "通用"
    }()
    // 批次處理所有正規表達式
    for (regex, replacement) in Self.preparedRegexPatterns(compatibleMode: compatibleMode) {
      strRAW = regex.stringByReplacingMatches(
        in: strRAW,
        options: [],
        range: NSRange(location: 0, length: strRAW.utf16.count),
        withTemplate: replacement
      )
    }
    // 正式整理格式，現在就開始去重複：
    var languages: [Bool] = []
    if let isCHSLanguage {
      languages.append(isCHSLanguage)
    } else {
      languages = [true, false]
    }
    var normCHS: Double = 0
    var normCHT: Double = 0
    var handledHashes = Set<Int>()
    strRAW.components(separatedBy: .newlines).forEach { lineData in
      guard !handledHashes.contains(lineData.hashValue) else { return }
      handledHashes.insert(lineData.hashValue)
      guard !lineData.isEmpty else { return }
      // 簡體中文的話，提取 1,2,4 號單元格；繁體中文的話，提取 1,3,4 號單元格。
      let arrCells = lineData.components(separatedBy: " ")
      guard arrCells.count >= 4 else { return }
      let phone = arrCells[3].description
      let phrase = arrCells[0].description
      // 廢掉空資料；之後無須再這樣處理。
      guard phrase.count * phone.count != 0 else { return }
      languages.forEach { isCHS in
        // 開始插入資料值。
        reverseLookupTable[phrase, default: []].insert(phone) // RevLookup
        let newUnigram = Self(
          key: phone,
          value: phrase,
          score: 0.0,
          count: Int(arrCells[isCHS ? 1 : 2]) ?? 0,
          category: .kanji
        )
        switch isCHS {
        case false:
          unigramTableCHT[.kanji, default: [:]][phone, default: []].insert(newUnigram)
          normCHT += newUnigram.normDelta ?? 0
        case true:
          unigramTableCHS[.kanji, default: [:]][phone, default: []].insert(newUnigram)
          normCHS += newUnigram.normDelta ?? 0
        }
      }
    }
    norm += [normCHS, normCHT].max() ?? 0
    NSLog(" - \(i18n): 成功生成單字語料辭典（權重待計算）。")
  }

  static func prepareRawUnweightedUnigramsForCNSKanjis(
    table: inout [String: VCDataBuilder.Unigram.GramSet],
    reverseLookupTable: inout [String: Set<String>]
  ) throws {
    try Self.loadSupplementaryKanjiRows(
      fromFileStem: "char-kanji-cns",
      category: .cns,
      logSuffix: "全字庫",
      table: &table,
      reverseLookupTable: &reverseLookupTable
    )
  }

  static func prepareRawUnweightedUnigramsForGBEXKanjis(
    table: inout [String: VCDataBuilder.Unigram.GramSet],
    reverseLookupTable: inout [String: Set<String>]
  ) throws {
    try Self.loadSupplementaryKanjiRows(
      fromFileStem: "char-kanji-gbex",
      category: .gbex,
      logSuffix: "GB18030-2022 擴充字",
      table: &table,
      reverseLookupTable: &reverseLookupTable
    )
  }

  /// CNS（全字庫）與 GBEX（GB18030-2022 擴充字）共用的載入器：
  /// 讀取單一檔案、每行兩個 Cell（字符＆對應讀音），以給定的類別分表收錄。
  private static func loadSupplementaryKanjiRows(
    fromFileStem fileStem: String,
    category: VCDataBuilder.Unigram.Category,
    logSuffix: String,
    table: inout [String: VCDataBuilder.Unigram.GramSet],
    reverseLookupTable: inout [String: Set<String>]
  ) throws {
    var strRAW = ""
    // 讀取內容
    do {
      let fileURL = try Bundle.module.findFiles(matching: fileStem, extension: "txt").first
      guard let fileURL else {
        fatalError(" - Exception happened when getting \(fileStem) data.")
      }
      strRAW += try String(contentsOf: fileURL, encoding: .utf8)
    } catch {
      NSLog(" - Exception happened when reading \(fileStem) data.")
      throw error
    }
    let i18n = "通用"
    // 批次處理所有正規表達式（為了資料保真度，此處不使用相容模式）。
    for (regex, replacement) in Self.preparedRegexPatterns(compatibleMode: false) {
      strRAW = regex.stringByReplacingMatches(
        in: strRAW,
        options: [],
        range: NSRange(location: 0, length: strRAW.utf16.count),
        withTemplate: replacement
      )
    }
    // 正式整理格式，現在就開始去重複：
    var handledHashes = Set<Int>()
    strRAW.components(separatedBy: .newlines).forEach { lineData in
      guard !handledHashes.contains(lineData.hashValue) else { return }
      handledHashes.insert(lineData.hashValue)
      guard !lineData.isEmpty else { return }
      // CNS 與 GBEX 僅有兩個 Cell。
      let arrCells = lineData.components(separatedBy: " ").prefix(2)
      guard arrCells.count == 2 else { return }
      let phone = arrCells[1].description
      let phrase = arrCells[0].description
      // 廢掉空資料；之後無須再這樣處理。
      guard phrase.count * phone.count != 0 else { return }
      // 開始插入資料值。
      reverseLookupTable[phrase, default: []].insert(phone) // RevLookup
      let newUnigram = Self(
        key: phone,
        value: phrase,
        score: -11,
        count: 0,
        category: category
      )
      table[phone, default: []].insert(newUnigram)
    }
    NSLog(" - \(i18n): 成功生成\(logSuffix)語料辭典（權重待計算）。")
  }
}

extension VCDataBuilder.Collector {
  func getZhuyinwen() -> [VCDataBuilder.Unigram] {
    do {
      // 注音文。
      let fileNameStem = "data-zhuyinwen"
      let fileURL = Bundle.module.url(forResource: fileNameStem, withExtension: "txt")
      guard let fileURL else { return [] }
      let dataStr = try String(contentsOf: fileURL, encoding: .utf8)
      var newUnigrams = [VCDataBuilder.Unigram]()
      dataStr.enumerateLines { currentLine, _ in
        let dataCells = currentLine.split(separator: " ")
        guard dataCells.count == 3 else { return }
        newUnigrams.append(
          .init(
            key: dataCells[1].description,
            value: dataCells[0].description,
            score: -1, // 注音文權重是 -1
            count: 0,
            category: .misc
          )
        )
      }
      return newUnigrams
    } catch {
      return []
    }
  }

  func getSymbols() -> [VCDataBuilder.Unigram] {
    do {
      // 符號。
      let fileNameStem = "data-symbols"
      let fileURL = Bundle.module.url(forResource: fileNameStem, withExtension: "txt")
      guard let fileURL else { return [] }
      let dataStr = try String(contentsOf: fileURL, encoding: .utf8)
      var newUnigrams = [VCDataBuilder.Unigram]()
      dataStr.enumerateLines { currentLine, _ in
        let dataCells = currentLine.split(separator: " ")
        guard dataCells.count == 2 else { return }
        newUnigrams.append(
          .init(
            key: dataCells[1].description,
            value: dataCells[0].description,
            score: -13, // 繪文字權重是 -13
            count: 0,
            category: .misc
          )
        )
      }
      return newUnigrams
    } catch {
      return []
    }
  }
}
