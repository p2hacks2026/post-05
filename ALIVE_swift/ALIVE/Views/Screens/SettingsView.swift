import SwiftUI
import AliveCore

/// 設定画面：音声・振動の ON/OFF と、みんなで作業する（近くの AL!VE を探す）。
/// 基本画面で上から下へスワイプすると開く（RootView）
struct SettingsView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine

    var body: some View {
        // 下から上へのスワイプで閉じるので、スクロールはしない（項目が少ないので収まる）
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("音・振動")
            toggleRow("鳴き声・寝息・いびき", binding(\.soundEnabled))
            note("名前を聞き取るためにマイクを使っている間は、iPhoneのサイレントモード中も鳴きます。")
            toggleRow("振動", binding(\.hapticsEnabled))
            SectionTitle("みんなで作業")
            toggleRow("近くの AL!VE を探す", searchBinding)
            note(groupNote)
            #if DEBUG
            // 開発中のビルドだけ：UWB が動かないシミュレータで試すため
            Toggle(isOn: Bindable(engine.group).skipDistance) {
                Text("距離を確かめずにつなぐ（デバッグ）").font(.system(size: 13)).foregroundStyle(Palette.textDim)
            }
            .frame(minHeight: 36)
            #endif
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 520)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func binding(_ kp: WritableKeyPath<Settings, Bool>) -> Binding<Bool> {
        Binding(
            get: { app.settings[keyPath: kp] },
            set: { v in app.updateSettings { $0[keyPath: kp] = v } }
        )
    }

    private var searchBinding: Binding<Bool> {
        Binding(get: { engine.group.searching }, set: { engine.setGroupSearching($0) })
    }

    private var groupNote: String {
        let group = engine.group
        guard group.searching else {
            return "ON にした iPhone どうしを30cm以内に並べると、AL!VE がそろって眠ります。"
        }
        if !group.members.isEmpty {
            return "\(group.members.count + 1)人でつながっています。誰かが起こすと、みんな起きます。"
        }
        if !GroupService.canMeasureDistance && !group.skipDistance {
            return "この iPhone は距離を測れないため、つながれません。"
        }
        return "探しています。ON にしたほかの iPhone の、30cm以内に置いてください。"
    }

    private func toggleRow(_ label: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(label).font(.system(size: 16)).foregroundStyle(Palette.text)
        }
        .frame(minHeight: 44)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.textDim)
            .lineSpacing(4)
            .padding(.top, 8)
    }
}
