import SwiftUI
import AliveCore

/// 設定画面：音声・振動の ON/OFF と、みんなで作業する（近くの AL!VE を探す）。
/// 基本画面で上から下へスワイプすると開く（RootView）
struct SettingsView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine

    /// 入力中のニックネーム（決定したときに保存する）
    @State private var nicknameDraft = ""
    @FocusState private var editingNickname: Bool
    /// ニックネームが無いのに「探す」を ON にしようとした
    @State private var needNickname = false

    var body: some View {
        // 下から上へのスワイプで閉じるので、スクロールはしない（項目が少ないので収まる）
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("音・振動")
            toggleRow("鳴き声・寝息・いびき", binding(\.soundEnabled))
            note("名前を聞き取るためにマイクを使っている間は、iPhoneのサイレントモード中も鳴きます。")
            toggleRow("振動", binding(\.hapticsEnabled))
            SectionTitle("みんなで作業")
            nicknameRow
            toggleRow("近くの AL!VE を探す", searchBinding)
            note(groupNote, warning: needNickname)
            #if DEBUG
            // 開発中のビルドだけ：UWB が動かないシミュレータで試すため
            Toggle(isOn: Bindable(engine.group).skipDistance) {
                Text("距離を確かめずに名前を出す（デバッグ）").font(.system(size: 13)).foregroundStyle(Palette.textDim)
            }
            .frame(minHeight: 36)
            #endif
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 520)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { nicknameDraft = app.nickname }
        .onChange(of: editingNickname) { _, editing in
            if !editing { commitNickname() }
        }
    }

    /// ニックネーム（近くの人の画面に浮かぶ。8文字まで）
    private var nicknameRow: some View {
        HStack(spacing: 12) {
            Text("ニックネーム").font(.system(size: 16)).foregroundStyle(Palette.text)
            TextField("", text: $nicknameDraft, prompt: Text("未設定").foregroundStyle(Palette.textFaint))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .focused($editingNickname)
                .onSubmit(commitNickname)
                .onChange(of: nicknameDraft) { _, value in
                    if value.count > Flock.nameLimit { nicknameDraft = String(value.prefix(Flock.nameLimit)) }
                }
        }
        .frame(minHeight: 44)
    }

    private func commitNickname() {
        let name = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        // 空にはできない（消したら元に戻す）
        guard !name.isEmpty else {
            nicknameDraft = app.nickname
            return
        }
        nicknameDraft = name
        engine.setNickname(name)
        needNickname = false
    }

    private func binding(_ kp: WritableKeyPath<Settings, Bool>) -> Binding<Bool> {
        Binding(
            get: { app.settings[keyPath: kp] },
            set: { v in app.updateSettings { $0[keyPath: kp] = v } }
        )
    }

    private var searchBinding: Binding<Bool> {
        Binding(get: { engine.group.searching }, set: { on in
            if on, !nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { commitNickname() }
            if engine.setGroupSearching(on) {
                needNickname = false
            } else {
                // ニックネームがまだ無い：入力欄に移る
                needNickname = true
                editingNickname = true
            }
        })
    }

    private var groupNote: String {
        let group = engine.group
        if needNickname { return "先にニックネームを入れてください。" }
        guard group.searching else {
            return "ON にすると、1m以内で ON にしている人の名前が出ます。お互いにタップするとつながり、AL!VE がそろって眠ります（4人まで）。"
        }
        if !group.members.isEmpty {
            let count = group.members.count + 1
            return group.isFull
                ? "\(count)人でつながっています。誰かが起こすと、みんな起きます。"
                : "\(count)人でつながっています。誰かが起こすと、みんな起きます。加わりたい人があなたの名前をタップすると、その人の名前が出ます。"
        }
        if !GroupService.canMeasureDistance && !group.skipDistance {
            return "この iPhone は距離を測れないため、つながれません。"
        }
        return "探しています。顔のまわりに出た名前をタップしてください。相手もあなたの名前をタップするとつながります。"
    }

    private func toggleRow(_ label: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(label).font(.system(size: 16)).foregroundStyle(Palette.text)
        }
        .frame(minHeight: 44)
    }

    private func note(_ text: String, warning: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 13, weight: warning ? .semibold : .regular))
            .foregroundStyle(warning ? Palette.surprise : Palette.textDim)
            .lineSpacing(4)
            .padding(.top, 8)
    }
}
