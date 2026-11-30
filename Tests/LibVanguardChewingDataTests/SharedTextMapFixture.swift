// (c) 2021 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
@testable import LibVanguardChewingData
import VanguardTrieKit

// MARK: - SharedTextMapFixture

/// 整個測試行程共用之一套 TextMap 產製物。
///
/// 產製鏈（Collector → 權重 → 健檢 → Trie → 組裝 TextMap）只走一次，多個用例共用。
/// 共享狀態全收在這個 actor 內：測試只取得唯讀查詢結果，取不到 Trie 本身。
/// `VanguardTrie.Trie` 是可變的 final class（生產側另有 `insert`／`clearAllContents`），
/// 故不為其標 `Sendable`；改以本 actor 界定「建置完成後唯讀」之範圍。
/// **需要改動 Trie 的用例**：自建 `VanguardTrie.Trie`，交給
/// `VCDataBuilder.VanguardTextMapDataBuilder.assembleTextMap(from:)` 組裝，不動共享實例。
actor SharedTextMapFixture {
  // MARK: Internal

  struct Artifact: Sendable {
    let fileName: String
    let textMap: String
  }

  static let shared = SharedTextMapFixture()

  /// 共享之 Collector（已完成權重折算）。
  func collector() async throws -> VCDataBuilder.Collector {
    try await builder().data
  }

  /// 是否有該讀音鍵之節點。
  func hasNode(readingKey: String) async throws -> Bool {
    try await trie().nodes.values.contains { $0.readingKey == readingKey }
  }

  /// 該讀音鍵節點之全部條目（查無節點即空陣列）。
  func entries(readingKey: String) async throws -> [VanguardTrie.Trie.Entry] {
    try await trie().nodes.values.first { $0.readingKey == readingKey }?.entries ?? []
  }

  /// 是否有任何節點帶有該前驗詞鏈之條目。
  func containsEntry(context: [String]) async throws -> Bool {
    try await trie().nodes.values.contains { node in
      node.entries.contains { $0.context == context }
    }
  }

  /// 共享之 TextMap 產物：全份內容只組裝一次。
  func artifacts() async throws -> [Artifact] {
    if let task = artifactsTask { return try await task.value }
    let task = Task { [self] () throws -> [Artifact] in
      let iterator = try await builder().getIteratorForLexiconAssemblyTask()
      var result = [Artifact]()
      for try await chunk in iterator {
        guard let textMap = String(data: chunk.data, encoding: .utf8) else {
          throw VCDataBuilder.Exception.errMsg("Shared TextMap chunk is not valid UTF-8.")
        }
        result.append(Artifact(fileName: chunk.fileName, textMap: textMap))
      }
      return result
    }
    artifactsTask = task
    return try await task.value
  }

  // MARK: Private

  /// 以 Task 快取建置結果：actor 可重入，兩個並行呼叫不得各建一份。
  private var builderTask: Task<VCDataBuilder.VanguardTextMapDataBuilder, any Error>?
  private var artifactsTask: Task<[Artifact], any Error>?

  private func builder() async throws -> VCDataBuilder.VanguardTextMapDataBuilder {
    if let task = builderTask { return try await task.value }
    let task = Task { () throws -> VCDataBuilder.VanguardTextMapDataBuilder in
      guard let builder = try await VCDataBuilder.VanguardTextMapDataBuilder(isCHS: nil) else {
        throw VCDataBuilder.Exception
          .errMsg("Unable to initialize the shared VanguardTextMapDataBuilder.")
      }
      return builder
    }
    builderTask = task
    return try await task.value
  }

  private func trie() async throws -> VanguardTrie.Trie {
    try await builder().mutexTrie4Typing.value
  }
}
