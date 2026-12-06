import SwiftUI
import AliveCore

/// 記録：今日と週間。棒グラフは「!」の形。
struct RecordsView: View {
    @Environment(AppStore.self) private var app

    private static let reasonLabel: [RewardReason: String] = [
        .studyBlock: "勉強10分",
        .sessionGoal: "集中達成",
        .taskFirstComplete: "タスク完了",
        .dailyAllTasks: "一日の全タスク達成",
        .debug: "デバッグ",
    ]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            content(now: ctx.date.timeIntervalSince1970 * 1000)
        }
        .background(Palette.bgAwake)
    }

    private func content(now: Ms) -> some View {
        let today = Stats.day(DayKey.of(now), sessions: app.sessions, tasks: app.tasks, energy: app.energy, daily: app.dailyAlive)
        let week = Stats.week(now: now, sessions: app.sessions, tasks: app.tasks, energy: app.energy, daily: app.dailyAlive)
        let maxMs = max(30 * 60_000, week.map(\.studyMs).max() ?? 0)
        let weekStudy = week.reduce(0) { $0 + $1.studyMs }
        let columns = [GridItem(.adaptive(minimum: 100), spacing: 8)]

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("今日")
                LazyVGrid(columns: columns, spacing: 8) {
                    stat("勉強時間", TimeFormat.duration(today.studyMs))
                    stat("達成セッション", "\(today.sessionsCompleted)")
                    stat("完了タスク", "\(today.tasksCompleted)")
                    stat("獲得した !", "\(today.energyEarned)", accent: true)
                    stat("休息", TimeFormat.duration(today.restMs))
                    stat("AL!VEの睡眠", TimeFormat.duration(today.sleepMs))
                    stat("起こした回数", "\(today.wakeUps)")
                }

                SectionTitle("この7日間の勉強")
                Card {
                    VStack(spacing: 8) {
                        HStack(alignment: .bottom, spacing: 0) {
                            ForEach(week) { d in
                                bang(d, isToday: d.key == today.key, maxMs: maxMs)
                            }
                        }
                        .frame(height: 190, alignment: .bottom)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("この7日間の勉強時間 合計\(TimeFormat.duration(weekStudy))")
                        Text("合計 \(TimeFormat.duration(weekStudy))（分）")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.textFaint)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }

                SectionTitle("累計")
                LazyVGrid(columns: columns, spacing: 8) {
                    stat("累計勉強", TimeFormat.duration(Stats.totalStudyMs(app.sessions)))
                    stat("継続日数", "\(Stats.studyStreak(app.sessions, now: now))日")
                    stat("完了タスク", "\(app.tasks.filter(\.done).count)")
                    stat("累計獲得 !", "\(app.energy.totalEarned)", accent: true)
                    stat("食べた !", "\(app.pet.totalEaten)")
                    stat("満腹度", "\(Int(app.pet.satiety.rounded()))")
                }

                SectionTitle("「!」の履歴")
                Card {
                    if app.energy.ledger.isEmpty {
                        Text("まだありません").foregroundStyle(Palette.textDim)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(app.energy.ledger.reversed().prefix(15)) { e in
                                HStack(spacing: 8) {
                                    Text(Self.reasonLabel[e.reason] ?? e.reason.rawValue)
                                        .foregroundStyle(Palette.text)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(Date(timeIntervalSince1970: e.at / 1000), format: .dateTime.month(.defaultDigits).day())
                                        .font(.system(size: 12))
                                        .foregroundStyle(Palette.textDim)
                                    Text("+\(e.amount)")
                                        .font(.system(size: 16, weight: .heavy))
                                        .foregroundStyle(Palette.energy)
                                        .frame(width: 36, alignment: .trailing)
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }
                }

                Text("勉強時間は設定・実施したセッションの記録で、センサーが勉強を証明するものではありません。AL!VEの睡眠時間とは別に記録しています。")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textFaint)
                    .lineSpacing(4)
                    .padding(.top, 20)
            }
            .padding(16)
            .padding(.bottom, 32)
        }
    }

    private func stat(_ label: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(Palette.textDim)
            Text(value).font(.system(size: 20, weight: .bold)).foregroundStyle(accent ? Palette.energy : Palette.text)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusMd))
    }

    /// 「!」の形の棒（縦棒＋点）
    private func bang(_ d: DayStats, isToday: Bool, maxMs: Ms) -> some View {
        let h = max(4, CGFloat(d.studyMs / maxMs) * 120)
        let c: Color = d.studyMs > 0 ? (isToday ? Palette.energy : Palette.face) : Palette.textFaint
        let value: String = d.studyMs <= 0 ? "" : d.studyMs < 60_000 ? "<1" : "\(Int((d.studyMs / 60_000).rounded()))"
        return VStack(spacing: 0) {
            Text(value).font(.system(size: 11)).foregroundStyle(Palette.textDim).padding(.bottom, 4)
            Capsule().fill(c).frame(width: 14, height: h)
            Circle().fill(c).frame(width: 14, height: 14).padding(.top, 6)
            Text(DayKey.weekdayLabel(d.key))
                .font(.system(size: 12))
                .foregroundStyle(isToday ? Palette.text : Palette.textDim)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }
}
