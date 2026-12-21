// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation

// MARK: - ETenDOSPlainBopomofo

/// 倚天中文 DOS 注音字序表（`LXAssembly.LXPlainBopomofo` 的唯讀對照）。
///
/// 產品端在 `enforceETenDOSCandidateSequence`（預設開啟）時，會對每個單音節讀音
/// 補上一組權重 `-9.5` 的倚天字序單字元圖；`VanguardLexiconDebugger` 欲代表產品
/// 候選池，必須以同一張表、同一次序補上同分數的元圖。
///
/// 資料內容取自 `LibVanguard` 的 `lxPlainBopomofo_RawData.swift`；合併規則亦照抄
/// `LXAssembly.LXPlainBopomofo.init()`（把 `ㄈㄨㄥˋ` 的兩軌字串接到 `ㄈㄥˋ` 之後），
/// 不得自行去重或重排。
struct ETenDOSPlainBopomofo: Sendable {
  // MARK: Lifecycle

  private init() {
    guard let url = Bundle.module.url(
      forResource: "ETenDOSSequence",
      withExtension: "json"
    ),
      let rawData = try? Data(contentsOf: url),
      let rawJSON = try? JSONDecoder().decode([String: [String: String]].self, from: rawData)
    else {
      self.dataMap = [:]
      return
    }
    var dataMapNew = rawJSON
    if let fung4 = dataMapNew["ㄈㄨㄥˋ"] {
      fung4.forEach { fKey, fValue in
        if let existingValue = dataMapNew["ㄈㄥˋ"]?[fKey] {
          dataMapNew["ㄈㄥˋ", default: [:]][fKey] = existingValue + fValue
        }
      }
    }
    self.dataMap = dataMapNew
  }

  // MARK: Internal

  static let shared = Self()

  func hasValues(for key: String) -> Bool {
    dataMap.keys.contains(key)
  }

  /// 回傳該讀音在指定語系軌的倚天字序；**不去重**，與產品端的
  /// `LXAssembly.LXPlainBopomofo.valuesFor` 一致。
  func values(for key: String, isCHS: Bool) -> [String] {
    let subKey = isCHS ? "S" : "T"
    guard let records = dataMap[key]?[subKey] else { return [] }
    return records.map(\.description)
  }

  // MARK: Private

  private let dataMap: [String: [String: String]]
}
