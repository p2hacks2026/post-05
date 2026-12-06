import SwiftUI
import AliveCore

/// タスク管理：未完了は「?」、完了すると「!」に変わる。
struct TasksView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine

    @State private var title = ""
    @State private var editing: TaskItem?
    @State private var toast: String?

    var body: some View {
        let p = Tasks.progress(app.tasks)
        // 未完了を上に
        let sorted = app.tasks.enumerated().sorted { a, b in
            a.element.done == b.element.done ? a.offset < b.offset : !a.element.done
        }.map(\.element)

        ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField("", text: $title, prompt: Text("新しいタスク（?）").foregroundStyle(Palette.textFaint))
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 14)
                        .frame(minHeight: Metrics.minTouch + 4)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusSm))
                        .submitLabel(.done)
                        .onSubmit(submit)
                        .accessibilityLabel("タスク名")
                    PrimaryButton(label: "追加", small: true, disabled: title.trimmingCharacters(in: .whitespaces).isEmpty, action: submit)
                }

                progressCard(p)
                    .padding(.vertical, 6)

                if sorted.isEmpty {
                    Text("まだ「?」はありません。やることを追加しよう。")
                        .font(.system(size: 15))
                        .foregroundStyle(Palette.textDim)
                        .padding(.top, 40)
                } else {
                    ForEach(sorted) { task in
                        TaskRow(task: task, onToggle: { toggle(task.id) }, onEdit: { editing = task })
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 32)
        }
        .background(Palette.bgAwake)
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(Palette.energy)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Palette.surfaceHigh, in: Capsule())
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: toast)
        .task(id: toast) {
            guard toast != nil else { return }
            if await pause(ms: 2200) { toast = nil }
        }
        .sheet(item: $editing) { task in
            EditTaskSheet(task: task)
                .presentationDetents([.medium])
        }
    }

    private func progressCard(_ p: (done: Int, total: Int, rate: Double)) -> some View {
        let percent = Int((p.rate * 100).rounded())
        return Card {
            VStack(spacing: 8) {
                HStack {
                    Text("\(p.done) / \(p.total) 達成").font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.text)
                    Spacer()
                    Text("\(percent)%").font(.system(size: 16)).foregroundStyle(Palette.textDim)
                }
                HStack {
                    ForEach(0..<10, id: \.self) { i in
                        let on = p.total > 0 && i < Int((p.rate * 10).rounded())
                        Text(on ? "!" : "?")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(on ? Palette.energy : Palette.textFaint)
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("達成率 \(percent)パーセント")
            }
        }
    }

    private func submit() {
        if app.addTask(title) { title = "" }
    }

    private func toggle(_ id: String) {
        let r = app.toggleTask(id: id)
        let sum = r.granted.reduce(0) { $0 + $1.amount }
        if sum > 0 {
            engine.dispatch(.reward(amount: sum))
            let bonus = r.granted.contains { $0.reason == .dailyAllTasks }
            toast = bonus ? "ぜんぶ達成! ! × \(sum)" : "! × \(sum) を手に入れた"
        } else if r.nowDone {
            toast = "!"
        }
    }
}

/// 1行。「?」→「!」の変化：くるっと回って弾ける
private struct TaskRow: View {
    let task: TaskItem
    let onToggle: () -> Void
    let onEdit: () -> Void

    @State private var shown: Bool?
    @State private var rot: Double = 0
    @State private var scale: CGFloat = 1

    var body: some View {
        let done = shown ?? task.done
        HStack(spacing: 0) {
            Button(action: onToggle) {
                Text(done ? "!" : "?")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(done ? Palette.energy : Palette.question)
                    .rotation3DEffect(.degrees(rot), axis: (x: 0, y: 1, z: 0))
                    .scaleEffect(scale)
                    .frame(width: 60, height: 56)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(task.title) を\(task.done ? "未完了に戻す" : "完了にする")")
            .accessibilityAddTraits(task.done ? .isSelected : [])

            Button(action: onEdit) {
                Text(task.title)
                    .font(.system(size: 16))
                    .foregroundStyle(task.done ? Palette.textDim : Palette.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("タップして編集")
        }
        .padding(.trailing, 12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusMd))
        .task(id: task.done) {
            guard let current = shown, current != task.done else {
                shown = task.done
                return
            }
            withAnimation(.easeIn(duration: 0.12)) { rot = 90 }
            if !(await pause(ms: 120)) { return }
            shown = task.done
            rot = -90
            withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { rot = 0 }
            withAnimation(.easeOut(duration: 0.12)) { scale = task.done ? 1.5 : 1.1 }
            if !(await pause(ms: 120)) { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.35)) { scale = 1 }
        }
    }
}

private struct EditTaskSheet: View {
    let task: TaskItem
    @Environment(AppStore.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("タスクを編集").font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.text)
            TextField("", text: $text)
                .font(.system(size: 16))
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 14)
                .frame(minHeight: Metrics.minTouch + 4)
                .background(Palette.surfaceHigh, in: RoundedRectangle(cornerRadius: Metrics.radiusSm))
            HStack(spacing: 8) {
                PrimaryButton(label: confirmDelete ? "本当に削除" : "削除", variant: .danger, small: true) {
                    if !confirmDelete {
                        confirmDelete = true
                        return
                    }
                    app.deleteTask(id: task.id)
                    dismiss()
                }
                Spacer()
                PrimaryButton(label: "やめる", variant: .ghost, small: true) { dismiss() }
                PrimaryButton(label: "保存", small: true, disabled: text.trimmingCharacters(in: .whitespaces).isEmpty) {
                    app.editTask(id: task.id, title: text)
                    dismiss()
                }
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
        .onAppear { text = task.title }
    }
}
