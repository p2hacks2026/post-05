import Foundation
import Observation
import AliveCore

/// 端末内に永続化する状態（記録・育成・タスク・設定）。
/// ロジックは AliveCore の純粋関数に任せ、ここでは組み立てと保存だけを行う。
struct PersistedState: Codable {
    var settings = Settings()
    var pet = PetState(now: nowMs())
    var energy = EnergyState()
    var tasks: [TaskItem] = []
    var sessions: [SessionRecord] = []
    var activeSession: ActiveSession?
    var dailyAlive: [String: DailyAliveRecord] = [:]

    init() {}

    /// 欠けた・壊れたフィールドは初期値で補う（旧版データ・破損対策）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PersistedState()
        settings = c.value(.settings, default: d.settings)
        pet = c.value(.pet, default: d.pet)
        energy = c.value(.energy, default: d.energy)
        tasks = c.value(.tasks, default: d.tasks)
        sessions = c.value(.sessions, default: d.sessions)
        activeSession = c.value(.activeSession, default: d.activeSession)
        dailyAlive = c.value(.dailyAlive, default: d.dailyAlive)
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
    var pet: PetState { data.pet }
    var energy: EnergyState { data.energy }
    var tasks: [TaskItem] { data.tasks }
    var sessions: [SessionRecord] { data.sessions }
    var activeSession: ActiveSession? { data.activeSession }
    var dailyAlive: [String: DailyAliveRecord] { data.dailyAlive }

    // MARK: 設定

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&data.settings)
        save()
        onSettingsChanged?(data.settings)
    }

    // MARK: タスク

    @discardableResult
    func addTask(_ title: String) -> Bool {
        guard data.tasks.count < Limits.maxTasks,
              let task = Tasks.create(id: IDs.make("task"), title: title, now: nowMs()) else { return false }
        data.tasks.insert(task, at: 0)
        save()
        return true
    }

    func editTask(id: String, title: String) {
        let t = Tasks.sanitizeTitle(title)
        guard !t.isEmpty, let i = data.tasks.firstIndex(where: { $0.id == id }) else { return }
        data.tasks[i].title = t
        save()
    }

    func deleteTask(id: String) {
        data.tasks.removeAll { $0.id == id }
        save()
    }

    /// 完了・取り消しを切り替え、付与された報酬を返す
    func toggleTask(id: String) -> (granted: [RewardEntry], nowDone: Bool) {
        let now = nowMs()
        guard let i = data.tasks.firstIndex(where: { $0.id == id }) else { return ([], false) }
        let (task, first) = Tasks.toggle(data.tasks[i], now: now)
        var tasks = data.tasks
        tasks[i] = task
        var entries: [RewardEntry] = []
        if first && Rewards.taskRewardsOn(data.energy, key: DayKey.of(now)) < RewardRules.standard.maxTaskRewardsPerDay {
            entries.append(Rewards.taskFirstComplete(task, now: now))
        }
        if task.done, let daily = Rewards.dailyAllTasks(tasks, now: now) {
            entries.append(daily)
        }
        let r = Rewards.grant(data.energy, entries)
        data.tasks = tasks
        data.energy = r.energy
        save()
        return (r.granted, task.done)
    }

    // MARK: 集中セッション

    @discardableResult
    func startFocus(kind: SessionKind, plannedMs: Ms, taskId: String?) -> ActiveSession {
        let s = ActiveSession.start(id: IDs.make("session"), kind: kind, plannedMs: plannedMs, now: nowMs(), taskId: taskId)
        data.activeSession = s
        save()
        return s
    }

    func pauseFocus() {
        guard let a = data.activeSession else { return }
        data.activeSession = a.paused(nowMs())
        save()
    }

    func resumeFocus() {
        guard let a = data.activeSession else { return }
        data.activeSession = a.resumed(nowMs())
        save()
    }

    func finishFocus() -> (record: SessionRecord, granted: [RewardEntry])? {
        guard let a = data.activeSession else { return nil }
        let record = a.finish(nowMs())
        let r = Rewards.grant(data.energy, Rewards.forSession(record))
        // 同じIDの記録が既にあれば置き換え（二重保存の防止）
        var sessions = data.sessions.filter { $0.id != record.id }
        sessions.append(record)
        data.sessions = Array(sessions.suffix(Limits.maxSessions))
        data.activeSession = nil
        data.energy = r.energy
        save()
        return (record, r.granted)
    }

    func noteSessionWakeUp() {
        guard data.activeSession != nil else { return }
        data.activeSession?.wakeUps += 1
        save()
    }

    // MARK: 「!」と育成

    func grant(_ entries: [RewardEntry]) -> [RewardEntry] {
        let r = Rewards.grant(data.energy, entries)
        if !r.granted.isEmpty {
            data.energy = r.energy
            save()
        }
        return r.granted
    }

    func feed() -> Bool {
        switch Feeding.feed(data.pet, data.energy, now: nowMs()) {
        case .success(let r):
            data.pet = r.pet
            data.energy = r.energy
            save()
            return true
        case .failure:
            return false
        }
    }

    func touchPet() {
        data.pet = Feeding.pet(data.pet)
        save()
    }

    func decayPet() {
        let next = Feeding.applyDecay(data.pet, now: nowMs())
        if next != data.pet {
            data.pet = next
            save()
        }
    }

    // MARK: 記録

    func logSleep(from start: Ms, to end: Ms) {
        data.dailyAlive = Stats.addSleep(data.dailyAlive, from: start, to: end)
        save()
    }

    func logWakeUp(at: Ms) {
        data.dailyAlive = Stats.addWakeUp(data.dailyAlive, at: at)
        save()
    }

    func resetAll() {
        data = PersistedState()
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
