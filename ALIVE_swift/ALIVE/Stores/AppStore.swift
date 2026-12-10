import Foundation
import Observation
import AliveCore

/// 端末内に永続化する状態（設定、呼び名、今日の睡眠画面のための記録）。
struct PersistedState: Codable {
    var settings = Settings()
    var sleepLog = SleepLog()
    /// AL!VE の呼び名。スタート画面で登録する（登録しなければ「AL!VE」）
    var callName = CallName.standard
    /// スタート画面を終えたか
    var onboarded = false
    /// ユーザのニックネーム（みんなで作業するときに、近くの人の画面に浮かぶ）。スタート画面で登録し、設定画面で変えられる。
    /// この機能より前に登録を済ませた人は空のまま（「近くの AL!VE を探す」を ON にする前に入れてもらう）
    var nickname = ""
    /// ユーザ固有の見た目（表情パーツの種類）。最初の起動時にランダムに選ぶ。nil ならまだ選んでいない
    var look: FaceLook?

    init() {}

    /// 欠けた・壊れたフィールドは初期値で補う（旧版データ・破損対策）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PersistedState()
        settings = c.value(.settings, default: d.settings)
        sleepLog = c.value(.sleepLog, default: d.sleepLog)
        callName = c.value(.callName, default: d.callName)
        onboarded = c.value(.onboarded, default: d.onboarded)
        nickname = c.value(.nickname, default: d.nickname)
        // 壊れていたら nil にして、選び直す
        look = c.value(.look, default: d.look)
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
        if data.look == nil {
            // 見た目を持っていなければ、ひとまずランダムに決めておく。スタート画面を通る人は、そこで3つの候補から選んだ顔に置き換わる。
            // 選んだあと（スタート画面を終えたあと）は変えない
            data.look = FaceLook.random()
            save()
        }
    }

    // MARK: 読み出し用

    var settings: Settings { data.settings }
    var sleepLog: SleepLog { data.sleepLog }
    var callName: CallName { data.callName }
    var onboarded: Bool { data.onboarded }
    var nickname: String { data.nickname }
    var look: FaceLook { data.look ?? .classic }

    // MARK: スタート画面

    /// 呼び名とニックネームを決めて、スタート画面を終える
    /// look：スタート画面で選んだ見た目。以後は変えない
    func completeOnboarding(callName: CallName, nickname: String, look: FaceLook) {
        data.callName = callName
        data.nickname = nickname
        data.look = look
        data.onboarded = true
        save()
    }

    #if DEBUG
    /// 開発中だけ：スタート画面からやり直す（起動オプション -debugChoose YES のとき）。
    /// 保存はしないので、途中でやめれば元のまま。最後まで進めば、選んだ顔と名前で保存し直す
    func debugRestartOnboarding() {
        data.onboarded = false
    }
    #endif

    /// 設定画面でニックネームを変える
    func setNickname(_ nickname: String) {
        guard nickname != data.nickname else { return }
        data.nickname = nickname
        save()
    }

    // MARK: 設定

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&data.settings)
        save()
        onSettingsChanged?(data.settings)
    }

    // MARK: 睡眠の記録

    /// 記録を変える。save が false なら保存はせず、次に保存するときにまとめて書く
    func updateSleepLog(save shouldSave: Bool, _ change: (inout SleepLog) -> Void) {
        change(&data.sleepLog)
        if shouldSave { save() }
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
