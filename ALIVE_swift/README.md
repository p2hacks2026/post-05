# AL!VE（Swift 版）— スマートフォンに、生命を。

Expo 版（`../AL!VE/ALIVE`）を、Swift / SwiftUI のネイティブ iOS アプリとして作り直したものです。
コンセプト・体験・仕様は Expo 版の README を正とし、ここでは Swift 版の構成と開発の進め方をまとめます。

> **状態：仕様書（AL!VE_仕様書）にない機能を削除した最小構成です。**
> デモ版にあった集中セッション・タスク・「!」の報酬と餌やり・記録画面・声で起こす・デバッグ画面などは削除しました。
> 仕様書にあって未実装の機能（スタート画面、寝起き状態、スワイプでの画面遷移、今日の睡眠画面など）はこれから追加します。

---

## 構成

```
AL!VE_swift/
  project.yml                 XcodeGen の設定（.xcodeproj はここから生成する）
  Packages/AliveCore/         ロジック層（Foundation のみ。Mac / Linux で単体テストできる）
    Sources/AliveCore/
      Models.swift            状態・イベント・記録などの型
      Config.swift            しきい値・時間・物理のパラメータ（調整はここ）
      AliveMachine.swift      感情 × 睡眠 の状態遷移（reducer）
      Face.swift              状態 → 表情・記号・色の意味
      MotionClassifier.swift  センサー値 → 持ち上げ・揺れ・設置などの推定
      Orientation.swift       端末の向き → AL!VE が起き直る向き
      SpringBody.swift        仮想的な身体（バネ・ダンパー・ひねり・目を回す）
      SleepLog.swift          過ごし方（起きている・寝ている・閉じている）と起こされた時刻の記録
      SleepDonut.swift        今日の睡眠画面のドーナツの並べ方（閉じた時間を縮める計算）
      CallName.swift          呼び名と、聞こえた言葉に名前が含まれるかの判定（読み＝ローマ字で比べる）
    Tests/AliveCoreTests/     単体テスト（XCTest）
  ALIVE/                      iOS アプリ層
    App/ALIVEApp.swift        エントリポイント
    App/Theme.swift           色・寸法
    Stores/AppStore.swift     永続化する設定と睡眠の記録（JSON ファイル）
    Stores/AliveEngine.swift  dispatch・TICK・副作用の実行・前面/背面の切り替え
    Services/                 端末機能
      MotionService.swift     Core Motion（判定と物理で CMMotionManager を共有）
      HapticsService.swift    Core Haptics（強さ・鋭さ・持続を自由に設計）
      AudioService.swift      鳴き声の再生・オーディオセッション
      VoiceService.swift      名前の聞き取り（SpeechAnalyzer。前面にある間はマイクを開き、声がした区間だけ文字にする）
      NameReading.swift       日本語 → 読み（ローマ字）。漢字・かなの表記ゆれをそろえる
      SelfMotionGuard.swift   自分の振動・音での誤検知防止／自動ロック抑止
    Physics/BodyPhysics.swift CADisplayLink で毎フレーム身体を動かす
    Views/Face/               顔・目・口・感情記号
    Views/RootView.swift      画面遷移（スワイプで設定画面・今日の睡眠画面を重ねる。設定画面は端末の上端の側から出る。向きは顔に合わせる）
    Views/Screens/            スタート画面（OnboardingView。名前の登録）・基本画面（HomeView）・設定画面（SettingsView）・今日の睡眠画面（SleepTodayView。過去12時間のドーナツ）
    Resources/Sounds/         鳴き声 WAV（Expo 版で生成したものをコピー）
```

**状態遷移の流れ：**
センサー／タップ／名前の呼びかけ → `AliveEngine.dispatch(event)` → `AliveMachine.reduce`（純粋関数）→ `{ 新しい状態, effects[] }` → effects（振動・音）をサービスで実行。

---

## 動かし方（Mac）

必要なもの：Xcode 26 以降、iOS 26 以降の iPhone（名前の聞き取りに SpeechAnalyzer を使うため）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)

```bash
brew install xcodegen
cd AL!VE_swift
xcodegen generate        # ALIVE.xcodeproj を生成
open ALIVE.xcodeproj
```

1. ターゲット ALIVE の「Signing & Capabilities」で自分の Team を選ぶ（`project.yml` には書かない）。
2. 必要なら Bundle Identifier を自分用に変える（初期値 `com.example.alive`）。
3. iPhone をつないで Run。

`.xcodeproj` は Git に入れません。ファイルを追加・移動したら `xcodegen generate` をやり直してください。

### ロジック層だけテストする（Mac / Linux / Windows の WSL）

```bash
cd Packages/AliveCore
swift test
```

Mac がないメンバーも、Swift を入れればロジックの変更とテストができます。

---

## Expo 版からの主な変更

| 項目 | Expo 版 | Swift 版 |
|---|---|---|
| 振動 | expo-haptics の決まった効果を並べる | Core Haptics で強さ・鋭さ・持続を設計（安心は「ふわっ」、怒りは低いうなり付き） |
| センサー | expo-sensors と Reanimated のセンサーを別々に購読 | CMMotionManager を1つだけ持ち、判定と物理で共有 |
| 物理 | Reanimated の worklet（UI スレッド） | CADisplayLink ＋ AliveCore の SpringBody |
| 保存 | zustand + AsyncStorage | Codable の JSON ファイル（欠けた項目は初期値で補う） |
---

## 役割分担と担当ファイル

| 担当 | 主なファイル |
|---|---|
| A：コア・データ（リード） | `AliveMachine.swift` `Models.swift` `Config.swift` `AppStore.swift` `AliveEngine.swift` `SettingsView` |
| B：センサー・物理 | `MotionClassifier.swift` `Orientation.swift` `SpringBody.swift` `MotionService.swift` `BodyPhysics.swift` `SelfMotionGuard.swift` |
| C：表現（顔・振動・音） | `Face.swift` `Views/Face/*` `HapticsService.swift` `AudioService.swift` `Theme.swift` `Resources/Sounds` |
| D：画面 | `HomeView` `RootView` `SleepTodayView` `OnboardingView` |

担当どうしの約束は `AliveEvent`（入力）と `AliveEffect`（出力）の2つの型です。変えるときは全員に知らせてください。

---

## 未確認・やること

### 実機での確認が必要な項目（Expo 版から引き継ぎ）
- 持ち上げ・揺れ・設置のしきい値（`Config.swift` の `MotionConfig`）が実際の扱い方に合っているか
- Core Haptics の振動パターンの感じ方と、自分の振動による誤検知が起きないか
- 物理演算の向き：Core Motion の座標を画面座標に直す符号（`BodyPhysics.step`）が正しいか。傾けた方向と逆に顔が動くなら、`gx` `gy` `lx` `ly` の符号を見直す
- 60fps で動くか（物理の値が毎フレーム更新されるので、重ければ顔の描画を Canvas にまとめる）

### 実機での確認が必要な項目（名前の聞き取り）
- SpeechAnalyzer がマイクの許可だけで動くか（音声認識の許可も求められるか）
- 名前の聞き取りやすさと、聞き違いの許し具合（`NameMatcher.allowedErrors`）。関係ない言葉で起きてしまわないか
- AL!VE 自身の鳴き声を名前と聞き違えないか
- マイクを開いたままでの電池の減り方（Xcode の Energy ゲージ）

### 仕様書にあって未実装の機能
- 「寝起き」状態と、仕様書のインタラクション一覧の反応（なでる、目・口を触る、連続タップ など）。名前を呼んだときの反応は、寝起きの代わりに通常の状態にしている
- 名前を呼んだときの「きょろきょろと声の主を探す」視線の動き
- 寝息・いびき・寝返り
- 表情パーツのランダム割り当て
