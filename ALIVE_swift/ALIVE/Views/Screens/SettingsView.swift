import SwiftUI
import AliveCore

/// 設定画面：音声・振動の ON/OFF。基本画面で上から下へスワイプすると開く（RootView）
struct SettingsView: View {
    @Environment(AppStore.self) private var app

    var body: some View {
        // 下から上へのスワイプで閉じるので、スクロールはしない（項目が少ないので収まる）
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("音・振動")
            toggleRow("鳴き声・寝息・いびき", binding(\.soundEnabled))
            note("名前を聞き取るためにマイクを使っている間は、iPhoneのサイレントモード中も鳴きます。")
            toggleRow("振動", binding(\.hapticsEnabled))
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

    private func toggleRow(_ label: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(label).font(.system(size: 16)).foregroundStyle(Palette.text)
        }
        .frame(minHeight: 52)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.textDim)
            .lineSpacing(4)
            .padding(.top, 8)
    }
}
