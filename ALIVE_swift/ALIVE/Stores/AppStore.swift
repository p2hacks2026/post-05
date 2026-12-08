import Foundation
import Observation
import AliveCore

/// 端末内に永続化する状態（設定）。
struct PersistedState: Codable {
    var settings = Settings()

    init() {}

    /// 欠けた・壊れたフィールドは初期値で補う（旧版データ・破損対策）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PersistedState()
        settings = c.value(.settings, default: d.settings)
    }
}

@MainActor
@Observable
final class AppStore {
    private(set) var data: PersistedState

    /// 設定が変わったときに AliveEngine へ知らせる
    @ObservationIgnored var onSettingsChanged: (@MainActor (Settings) -> Void)?

    private let fileURL: URL

    init(fileName: String = "alive-app-v1.json") {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        fileURL = dir.appendingPathComponent(fileName)
        data = Self.load(from: fileURL)
    }

    // MARK: 読み出し用

    var settings: Settings { data.settings }

    // MARK: 設定

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&data.settings)
        save()
        onSettingsChanged?(data.settings)
    }

    // MARK: 保存

    private static func load(from url: URL) -> PersistedState {
        guard let raw = try? Data(contentsOf: url) else { return PersistedState() }
        do {
            return try JSONDecoder().decode(PersistedState.self, from: raw)
        } catch {
            // 壊れたデータでもアプリは起動させる（元ファイルは退避して残す）
            print("[store] decode failed: \(error)")
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("broken"))
            return PersistedState()
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let raw = try JSONEncoder().encode(data)
            try raw.write(to: fileURL, options: [.atomic])
        } catch {
            // 保存に失敗してもアプリは止めない
            print("[store] save failed: \(error)")
        }
    }
}
