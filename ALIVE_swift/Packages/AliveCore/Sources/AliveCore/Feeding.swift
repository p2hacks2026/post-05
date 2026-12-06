import Foundation

/// 餌やり・育成。AL!VE は勉強しなくても死なないし、極端に苦しまない。
/// 満腹度はゆっくり減るだけで、下限でも「元気がない顔」になるのみ。
public enum Feeding {
    public static func applyDecay(_ pet: PetState, now: Ms, rules: PetRules = .standard) -> PetState {
        let dt = now - pet.lastDecayAt
        guard dt >= rules.satietyDecayEveryMs else { return pet }
        let steps = (dt / rules.satietyDecayEveryMs).rounded(.down)
        var p = pet
        p.satiety = clamp(pet.satiety - steps)
        // 機嫌は 50 に向かってゆっくり戻るだけ
        p.mood = clamp(pet.mood > 50 ? Swift.max(50, pet.mood - steps) : pet.mood)
        p.lastDecayAt = pet.lastDecayAt + steps * rules.satietyDecayEveryMs
        return p
    }

    public enum FeedError: Error, Equatable {
        case noEnergy
    }

    public static func feed(_ pet: PetState, _ energy: EnergyState, now: Ms, rules: PetRules = .standard) -> Result<(pet: PetState, energy: EnergyState), FeedError> {
        guard energy.balance >= 1 else { return .failure(.noEnergy) }
        var p = applyDecay(pet, now: now, rules: rules)
        p.satiety = clamp(p.satiety + rules.satietyPerFood)
        p.mood = clamp(p.mood + rules.moodPerFood)
        p.affection = clamp(p.affection + rules.affectionPerFood)
        p.totalEaten += 1
        var e = energy
        e.balance -= 1
        return .success((p, e))
    }

    /// なでる（タップ）で少しだけ愛着が増える
    public static func pet(_ pet: PetState) -> PetState {
        var p = pet
        p.affection = clamp(p.affection + 0.5)
        return p
    }
}

public enum Tasks {
    public static func sanitizeTitle(_ title: String) -> String {
        let collapsed = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(Limits.maxTaskTitle))
    }

    public static func create(id: String, title: String, now: Ms) -> TaskItem? {
        let t = sanitizeTitle(title)
        guard !t.isEmpty else { return nil }
        return TaskItem(id: id, title: t, done: false, createdAt: now, completedAt: nil, firstCompletedAt: nil)
    }

    /// 完了/取り消しを切り替える。初回完了かどうかを返す
    public static func toggle(_ task: TaskItem, now: Ms) -> (task: TaskItem, firstCompletion: Bool) {
        var t = task
        if task.done {
            t.done = false
            t.completedAt = nil
            return (t, false)
        }
        let first = task.firstCompletedAt == nil
        t.done = true
        t.completedAt = now
        t.firstCompletedAt = task.firstCompletedAt ?? now
        return (t, first)
    }

    public static func progress(_ tasks: [TaskItem]) -> (done: Int, total: Int, rate: Double) {
        let total = tasks.count
        let done = tasks.filter { $0.done }.count
        return (done, total, total == 0 ? 0 : Double(done) / Double(total))
    }
}
