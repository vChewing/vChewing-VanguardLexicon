// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Yukuaki

// MARK: - VanguardTextMapReader

/// `.txtMap` 詞庫的唯讀存取器。
///
/// VALUES 支援 A／B／C／D 四種行型別；C 為單筆詞條，D 為同值同型別的
/// 2～16 筆前文詞條。兩者的 `contextCell` 都最多承載兩層前文。
///
/// - Important: 本類別的每一項取捨都以 libVanguard 之 `TrieKit.TrieIO` 與
///   `LexiconAssembly.LXFacade` 為準：標頭格式、候選池組成、語系軌取捨、權重正負號
///   一路對齊。驗證器一旦比產品寬鬆，就會把「產品其實讀不進來／組不出來」的詞庫判成
///   合格，於是「驗證通過」失去意義。
///
///   明知而未對齊者只有兩處，兩者都不影響組句判定：
///   1. **舊格式**：產品仍收 legacy 的四欄合併列與裸數字 grouped 列，本類別一律視為
///      畸形並報錯——先鋒語料庫只產 v2.0 的四種行型別，寬收只會讓手改壞的檔案蒙混過關。
///   2. **半形變體**：產品會為 `_punct` 之鍵補上半形變體詞條，本類別不做——那些鍵是
///      標點與特殊符号，不參與本工具驗證的讀音鏈組句。
///
///   另：產品在 `enforceETenDOSCandidateSequence`（預設開啟）時會以權重 `-9.5`
///   補入倚天中文 DOS 字序單字；本類別的 `isETenDOSEnabled` 控制是否比照補入，
///   驗證器預設關閉以維持測資原貌，CLI 入口預設開啟以代表產品候選池。
final class VanguardTextMapReader {
  // MARK: Lifecycle

  init(
    url: URL,
    locale: Locale = .cht,
    isCNSEnabled: Bool = false,
    isETenDOSEnabled: Bool = false
  )
    throws {
    self.url = url
    self.locale = locale
    self.isCNSEnabled = isCNSEnabled
    self.isETenDOSEnabled = isETenDOSEnabled
    let text = try String(contentsOf: url, encoding: .utf8)
    var lines = text.components(separatedBy: "\n")
    while let last = lines.last, last.isEmpty { lines.removeLast() }

    let headerPragma = "#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER"
    let valuesPragma = "#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES"
    let keyMapPragma = "#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP"
    // libVanguard 之 `parseTextMap` 要求第一行是 HEADER 標記、次行是 `VERSION\t2.0`，
    // 之後的標頭欄位一律 TAB 分隔。此處不從寬：以空白分隔的標頭在產品端根本讀不進來。
    guard lines.first == headerPragma else {
      throw DebuggerError.malformedTextMap("第一行必須是 `\(headerPragma)`。")
    }
    guard lines.count > 1 else {
      throw DebuggerError.malformedTextMap("詞庫缺少 `VERSION\\t2.0` 行。")
    }
    let versionFields = lines[1].components(separatedBy: "\t")
    guard versionFields.count == 2, versionFields[0] == "VERSION",
          versionFields[1].trimmingCharacters(in: .whitespaces) == "2.0"
    else {
      throw DebuggerError.malformedTextMap("第二行必須是 `VERSION\\t2.0`。")
    }
    guard let valuesIndex = lines.firstIndex(of: valuesPragma),
          let keyMapIndex = lines.firstIndex(of: keyMapPragma),
          keyMapIndex > valuesIndex
    else {
      throw DebuggerError.malformedTextMap("找不到 `\(valuesPragma)` 或 `\(keyMapPragma)` 區段標記。")
    }

    var separator = "-"
    var defaultProbs = [Int: Double]()
    var isTyping = false
    for line in lines[2 ..< valuesIndex] {
      let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
      guard fields.count >= 2 else { continue }
      switch fields[0] {
      case "READING_SEPARATOR":
        separator = fields[1].trimmingCharacters(in: .whitespaces)
      case "TYPE":
        isTyping = fields[1].trimmingCharacters(in: .whitespaces) == "TYPING"
      default:
        guard fields[0].hasPrefix("DEFAULT_PROB_") else { continue }
        guard let typeID = Int(fields[0].dropFirst("DEFAULT_PROB_".count)) else { continue }
        guard let probability = Double(fields[1].trimmingCharacters(in: .whitespaces)) else {
          continue
        }
        defaultProbs[typeID] = probability
      }
    }
    guard isTyping else {
      throw DebuggerError.malformedTextMap("本工具只處理標了 `TYPE\\tTYPING` 的詞庫。")
    }
    self.readingSeparator = separator.isEmpty ? "-" : separator
    self.defaultProbs = defaultProbs

    self.valueLines = Array(lines[(valuesIndex + 1) ..< keyMapIndex])

    var table = [String: (start: Int, count: Int)]()
    for line in lines[(keyMapIndex + 1)...] {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard fields.count >= 3 else { continue }
      guard let start = Int(fields[1]), let count = Int(fields[2]) else { continue }
      table[fields[0]] = (start, count)
    }
    self.keyTable = table

    var detectedNorm: Double?
    var contextual = false
    for line in valueLines {
      if line.hasPrefix("_NORM\t") {
        let fields = line.components(separatedBy: "\t")
        if fields.count >= 2 { detectedNorm = Double(fields[1]) }
      } else if !line.hasPrefix("@"), !line.hasPrefix(">") {
        let tabCount = line.reduce(0) { $0 + ($1 == "\t" ? 1 : 0) }
        if tabCount >= 3 { contextual = true }
      }
    }
    self.norm = detectedNorm
    self.hasContextualEntries = contextual
    try validateAllValueLines()
  }

  // MARK: Internal

  /// 詞條語系取捨。
  enum Locale: String {
    /// 只取繁體軌那一格（等價於產品的 `entryType == .cht`）。
    case cht
    /// 只取簡體軌那一格（等價於產品的 `entryType == .chs`）。
    case chs
    /// 兩格都收（產品之 typing 查詢不做這種事；僅供全量檢視用途）。
    case both
  }

  let url: URL
  let locale: Locale
  /// 是否一併收 CNS／GBEX 之補充詞條，對應產品之 `cnsEnabled` 偏好。
  ///
  /// 產品端之 `cns`（型別 7）與 `gbex`（型別 11）是獨立於原廠核心之外的補充供給，
  /// 只在 CNS 模式開啟時才併入候選池。預設關閉。
  let isCNSEnabled: Bool
  /// 是否併入倚天中文 DOS 字序單字元圖（權重 `-9.5`），對應產品之
  /// `enforceETenDOSCandidateSequence`（預設開啟，CLI 入口預設併入）。
  let isETenDOSEnabled: Bool
  let readingSeparator: String
  let norm: Double?
  let hasContextualEntries: Bool

  var keyCount: Int { keyTable.count }
  var entryLineCount: Int { valueLines.count }

  /// 查詢某組讀音對應的全部詞條。
  ///
  /// - Important: **只回本軌的詞條**。產品的原廠核心查詢是
  ///   `factoryUnigramsFor(entryType: isCHS ? .chs : .cht)`，再於 `makeFactoryUnigrams`
  ///   逐條 `where entry.typeID == entryType` 過濾；另一軌那一格從不進入候選池。
  ///   驗證器若把兩軌並列再排先後，就會造出產品裡根本不存在的「繁簡互搶」現象
  ///   （零頻次之繁簡對位詞條同分時尤其明顯）。
  func grams(forKeys keys: [String]) -> [Yukuaki.Gram] {
    let cacheKey = keys.joined(separator: readingSeparator)
    if let cached = gramCache[cacheKey] { return cached }
    var grams = [Yukuaki.Gram]()
    if let range = keyTable[cacheKey] {
      grams = decode(range, keys: keys, locale: locale)
    }
    if isETenDOSEnabled, keys.count == 1 {
      grams += etenDOSGrams(for: keys)
    }
    gramCache[cacheKey] = grams
    return grams
  }

  /// 反查：值 → 該值可用的讀音鏈（只收 `values` 內的值）。
  ///
  /// - Note: 需掃過整份 `_KEY_LINE_MAP`，故只建議在「批次驗證」時呼叫一次。
  func readingsIndex(forValues values: Set<String>) -> [String: [[String]]] {
    var result = [String: [[String]]]()
    for (key, range) in keyTable {
      let keys = key.components(separatedBy: readingSeparator)
      for gram in decode(range, keys: keys, locale: locale) where values.contains(gram.current) {
        result[gram.current, default: []].append(keys)
      }
    }
    return result
  }

  /// 某組讀音是否至少有一條詞條。
  func hasGrams(forKeys keys: [String]) -> Bool {
    if keyTable[keys.joined(separator: readingSeparator)] != nil { return true }
    guard isETenDOSEnabled, keys.count == 1 else { return false }
    return ETenDOSPlainBopomofo.shared.hasValues(for: keys[0])
  }

  // MARK: Private

  /// 詞條型別。與 `VanguardTrie.Trie.EntryType` 的原始值對應（`LX_TrieKitImpl.swift`）。
  private enum EntryType {
    static let langNeutral = 1
    static let meta = 2
    static let revLookup = 3
    static let letterPunctuations = 4
    static let chs = 5
    static let cht = 6
    static let cns = 7
    static let nonKanji = 8
    static let symbolPhrases = 9
    static let zhuyinwen = 10
    static let gbex = 11
  }

  private let valueLines: [String]
  private let keyTable: [String: (start: Int, count: Int)]
  private let defaultProbs: [Int: Double]
  private var gramCache = [String: [Yukuaki.Gram]]()

  /// 倚天中文 DOS 字序供應：每字權重 `-9.5`，次序與產品端完全一致。
  private func etenDOSGrams(for keys: [String]) -> [Yukuaki.Gram] {
    guard let key = keys.first else { return [] }
    let values: [String] = switch locale {
    case .cht: ETenDOSPlainBopomofo.shared.values(for: key, isCHS: false)
    case .chs: ETenDOSPlainBopomofo.shared.values(for: key, isCHS: true)
    case .both:
      ETenDOSPlainBopomofo.shared.values(for: key, isCHS: false)
        + ETenDOSPlainBopomofo.shared.values(for: key, isCHS: true)
    }
    return values.map {
      Yukuaki.Gram(keyArray: keys, current: $0, probability: -9.5)
    }
  }

  private func decode(
    _ range: (start: Int, count: Int),
    keys: [String],
    locale: Locale
  )
    -> [Yukuaki.Gram] {
    var grams = [Yukuaki.Gram]()
    for offset in 0 ..< range.count {
      let index = range.start + offset
      guard valueLines.indices.contains(index) else { continue }
      grams.append(contentsOf: parseValueLine(valueLines[index], keys: keys, locale: locale))
    }
    return grams
  }

  /// 該型別是否落在「本次查詢的候選池」內。
  ///
  /// 依 libVanguard `LXFacade.unigramsFor` 的實際取用組合：
  ///   * 原廠核心：`langNeutral`（1）、本軌之 `chs`（5）或 `cht`（6）、`nonKanji`（8）、
  ///     `symbolPhrases`（9）、`zhuyinwen`（10）；
  ///   * `letterPunctuations`（4）只在 `_` 開頭之鍵（標點、特殊符號）才會被查；
  ///   * `cns`（7）與 `gbex`（11）走 `supplementalCNSAndGBEXUnigramsFor`，須 CNS 模式；
  ///   * `meta`（2，`_NORM`／`_BUILD_TIMESTAMP` 等）與 `revLookup`（3）不是詞條。
  private func accepts(typeID: Int, keys: [String]) -> Bool {
    switch typeID {
    case EntryType.meta, EntryType.revLookup:
      return false
    case EntryType.cns, EntryType.gbex:
      return isCNSEnabled
    case EntryType.letterPunctuations:
      return keys.first?.hasPrefix("_") ?? false
    default:
      return true
    }
  }

  /// 權重正負號正規化：與 libVanguard `makeFactoryUnigrams` 一致，正值一律翻成負值。
  ///
  /// 舊詞庫曾以絕對值承載權重；產品端在建立元圖時就把它翻負，驗證器不翻就會與產品
  /// 反向排序。
  private func score(of probability: Double) -> Double {
    probability > 0 ? -probability : probability
  }

  /// 前文條目（C／D）只取本軌。
  ///
  /// 前文條目綁的是一組具體字串（詞值＋前文鏈），跨軌並列只會讓「不要再這樣」在繁體軌
  /// 以簡體字形勝出——兩列的機率完全相同，取捨僅剩檔案順序。
  private func isOwnLane(typeID: Int, locale: Locale) -> Bool {
    switch (typeID, locale) {
    case (EntryType.chs, .cht), (EntryType.cht, .chs): false
    default: true
    }
  }

  private func validateAllValueLines() throws {
    for (index, line) in valueLines.enumerated() {
      do {
        _ = try parseValidatedValueLine(line, keys: [], locale: .both)
      } catch {
        throw DebuggerError.malformedTextMap("VALUES 第 \(index + 1) 行無效：\(error.localizedDescription)")
      }
    }
  }

  private func parseValueLine(
    _ line: String,
    keys: [String],
    locale: Locale
  )
    -> [Yukuaki.Gram] {
    (try? parseValidatedValueLine(line, keys: keys, locale: locale)) ?? []
  }

  private func parseValidatedValueLine(
    _ line: String,
    keys: [String],
    locale: Locale
  )
    throws -> [Yukuaki.Gram] {
    let fields = line.components(separatedBy: "\t")
    guard let first = fields.first, !first.isEmpty else {
      throw DebuggerError.malformedTextMap("空 VALUES 行。")
    }

    // 型別 B：`@機率\t簡體格\t繁體格`。
    //
    // - `@` 後不是有限機率時，仍可能是以 `@` 起首的 C 裸詞值（見下方型別 C 之分支）。
    // - 產品的 typing 查詢只取本軌那一格（`entry.typeID == entryType`），故此處同理：
    //   繁中軌拿到的是繁體格、簡中軌拿到的是簡體格，另一格連候選都不是。兩格同分互搶
    //   在產品裡不可能發生，驗證器也不該讓它發生。
    if fields.count == 3, first.hasPrefix("@"),
       let probability = Double(first.dropFirst()), probability.isFinite {
      let chsValues = try decodeCell(fields[1], allowsEmptyCell: true)
      let chtValues = try decodeCell(fields[2], allowsEmptyCell: true)
      let values: [String] = switch locale {
      case .cht: chtValues
      case .chs: chsValues
      case .both: chtValues + chsValues.filter { !chtValues.contains($0) }
      }
      return values.map {
        Yukuaki.Gram(keyArray: keys, current: $0, probability: score(of: probability))
      }
    }

    // 三／四欄仍可能是以 `>` 起首的 C 裸詞值。
    if first.hasPrefix(">"), fields.count == 2 {
      guard let typeID = Int(first.dropFirst()),
            let probability = defaultProbs[typeID], probability.isFinite
      else {
        throw DebuggerError.malformedTextMap("型別 A 必須引用有效 DEFAULT_PROB。")
      }
      let values = try decodeCell(fields[1])
      guard accepts(typeID: typeID, keys: keys) else { return [] }
      return values.map {
        Yukuaki.Gram(keyArray: keys, current: $0, probability: score(of: probability))
      }
    }

    if first.hasPrefix("!"), fields.count > 4 {
      guard fields.count % 2 == 0 else {
        throw DebuggerError.malformedTextMap("型別 D 必須是 2 + 2n 欄。")
      }
      let pairCount = (fields.count - 2) / 2
      guard (2 ... 16).contains(pairCount) else {
        throw DebuggerError.malformedTextMap("型別 D 每行須含 2～16 筆詞條。")
      }
      let value = String(first.dropFirst())
      try validateBareValue(value)
      guard let typeID = Int(fields[1]) else {
        throw DebuggerError.malformedTextMap("型別 D 的 typeID 無效。")
      }
      var pairs: [(probability: Double, context: [String])] = []
      for pairIndex in 0 ..< pairCount {
        let probabilityIndex = 2 + pairIndex * 2
        let probability = try finiteProbability(fields[probabilityIndex])
        let context = try decodeCell(fields[probabilityIndex + 1])
        guard (1 ... 2).contains(context.count) else {
          throw DebuggerError.malformedTextMap("v2.0 前文須為一或兩層。")
        }
        pairs.append((probability, context))
      }
      guard accepts(typeID: typeID, keys: keys),
            isOwnLane(typeID: typeID, locale: locale) else { return [] }
      return pairs.map { pair in
        makeGram(value: value, probability: pair.probability, context: pair.context, keys: keys)
      }
    }

    guard fields.count == 3 || fields.count == 4,
          let typeID = Int(fields[2])
    else {
      throw DebuggerError.malformedTextMap("型別 C 必須恰好三或四欄。")
    }
    let probability = try finiteProbability(fields[1])
    let value = fields[0]
    try validateBareValue(value)
    let context = try fields.count == 4 ? decodeCell(fields[3]) : []
    guard context.count <= 2, fields.count == 3 || !context.isEmpty else {
      throw DebuggerError.malformedTextMap("型別 C 有前文欄時，須含一或兩個 token。")
    }
    guard accepts(typeID: typeID, keys: keys),
          isOwnLane(typeID: typeID, locale: locale) else { return [] }
    return [makeGram(value: value, probability: probability, context: context, keys: keys)]
  }

  private func makeGram(
    value: String,
    probability: Double,
    context: [String],
    keys: [String]
  )
    -> Yukuaki.Gram {
    Yukuaki.Gram(
      keyArray: keys,
      current: value,
      previous: context.last,
      anterior: context.count == 2 ? context[0] : nil,
      probability: score(of: probability)
    )
  }

  private func finiteProbability(_ rawValue: String) throws -> Double {
    guard let probability = Double(rawValue), probability.isFinite else {
      throw DebuggerError.malformedTextMap("機率必須是有限 Double。")
    }
    return probability
  }

  private func validateBareValue(_ value: String) throws {
    guard !value.isEmpty else { throw DebuggerError.malformedTextMap("詞值不得為空。") }
    for scalar in value.unicodeScalars {
      guard !isStructuralControl(scalar) else {
        throw DebuggerError.malformedTextMap("裸詞值不得含控制字元。")
      }
    }
  }

  /// 只拒絕會破壞文字格式的 Cc／換行；ZWJ 等 Cf 是合法詞值成分。
  private func isStructuralControl(_ scalar: UnicodeScalar) -> Bool {
    scalar.properties.generalCategory == .control || CharacterSet.newlines.contains(scalar)
  }

  /// 嚴格解開 escaped-pipe cell；只有 B 的任一侧允許以空字串表示空集合。
  private func decodeCell(
    _ cell: String,
    allowsEmptyCell: Bool = false
  )
    throws -> [String] {
    if cell.isEmpty {
      if allowsEmptyCell { return [] }
      throw DebuggerError.malformedTextMap("空 grouped cell。")
    }
    if cell == "\u{7}" { return [] }

    var tokens = [String]()
    var current = ""
    var escaping = false

    func finishToken() throws {
      guard !current.isEmpty else { throw DebuggerError.malformedTextMap("grouped cell 不得含空 token。") }
      tokens.append(current)
      current = ""
    }

    // 必須逐 Unicode scalar 掃描，不可逐 Character：轉義空格 `\s` 若緊接組合符（真詞庫
    // 第 115,279 行顏文字 `(\s͒˃⌂˂\s͒)` 的 U+0352 COMBINING FERMATA 即是），Character
    // 迭代會把「s」與組合符併成單一字群，令合法跳脫被誤判為未知跳脫而整份詞庫載不進來。
    // 產製端 `DataBuilder_VanguardTextMap.escapeGroupedValue` 本來就逐 scalar 掃描。
    for scalar in cell.unicodeScalars {
      if escaping {
        switch scalar {
        case "\\": current.unicodeScalars.append("\\")
        case "|": current.unicodeScalars.append("|")
        case "s": current.unicodeScalars.append(" ")
        case "a": current.unicodeScalars.append("\u{7}")
        default: throw DebuggerError.malformedTextMap("未知跳脫：\\\(scalar)。")
        }
        escaping = false
        continue
      }
      switch scalar {
      case "\\":
        escaping = true
      case "|":
        try finishToken()
      default:
        if (scalar.isASCII && CharacterSet.whitespacesAndNewlines.contains(scalar))
          || isStructuralControl(scalar) {
          throw DebuggerError.malformedTextMap("grouped cell 含未跳脫 ASCII 空白或裸控制字元。")
        }
        current.unicodeScalars.append(scalar)
      }
    }
    guard !escaping else { throw DebuggerError.malformedTextMap("跳脫字元後缺字。") }
    try finishToken()
    return tokens
  }
}
