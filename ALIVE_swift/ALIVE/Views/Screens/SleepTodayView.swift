import SwiftUI

/// 今日の睡眠画面。基本画面で下から上へスワイプすると開く（RootView）。
///
/// いまは画面の遷移だけを作った仮の画面。
/// 12時間で一周する円グラフ（起きている時間・寝ている時間・アプリを閉じている時間）は別の作業で作る。
struct SleepTodayView: View {
    var body: some View {
        // 下から出てくる画面なので、中身はマーク（下端の Zzz）の側に寄せる
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            SectionTitle("今日の睡眠")
        }
        .frame(maxWidth: 520)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
