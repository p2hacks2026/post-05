# AL!VE（Swift 版）— スマートフォンに、生命を。

Expo 版（`../AL!VE/ALIVE`）を、Swift / SwiftUI のネイティブ iOS アプリとして作り直したものです。
コンセプト・体験・仕様は Expo 版の README を正とし、ここでは Swift 版の構成と開発の進め方をまとめます。

> **状態：プロトタイプの移植直後です。**
> ロジック層（AliveCore）は Linux 上の Swift 6.0.3 でビルドし、**54件のテストがすべて成功**することを確認しました。
> iOS アプリ層（SwiftUI・Core Motion など）は **まだ一度も Xcode でビルドしていません**。最初に Mac でビルドを通すところから始めてください。

---

## 構成

```
AL!VE_swift/
  project.yml                 XcodeGen の設定（.xcodeproj はここから生成する）
  Packages/AliveCore/         ロジック層（Foundation のみ。Mac / Linux で単体テストできる）
    Sources/AliveCore/
      Models.swift            状態・イベント・記録などの型
      Config.swift            しきい値・時間・報酬・物理のパラメータ（調整はここ）
      AliveMachine.swift      感情 × 睡眠 × 集中 の状態遷移（reducer）
      Face.swift              状態 → 表情・記号・色の意味
      MotionClassifier.swift  センサー値 → 持ち上げ・揺れ・設置などの推定
      Orientation.swift       端末の向き → AL!VE が起き直る向き
      SpringBody.swift        仮想的な身体（バネ・ダンパー・ひねり・目を回す）
      FocusSession.swift      集中セッションの時間計算
      Rewards.swift           「!」の報酬計算と重複防止
      Feeding.swift           餌やり・満腹度・タスク
      Stats.swift             日別・週別の記録
      WakeWords.swift         声で起こすときの呼びかけ語の判定
      TimeUtil.swift          日付キー・時間表示
    Tests/AliveCoreTests/     単体テスト（XCTest）
  ALIVE/                      iOS アプリ層
    App/ALIVEApp.swift        エントリポイント・画面遷移（Router）
    App/Theme.swift           色・寸法
    Stores/AppStore.swift     永続化する状態（JSON ファイル）
    Stores/AliveEngine.swift  dispatch・TICK・副作用の実行・前面/背面の切り替え
    Services/                 端末機能
      MotionService.swift     Core Motion（判定と物理で CMMotionManager を共有）
      HapticsService.swift    Core Haptics（強さ・鋭さ・持続を自由に設計）
      AudioService.swift      鳴き声の再生・オーディオセッション
      VoiceWakeService.swift  声で起こす（Speech・端末内認識のみ）
      SelfMotionGuard.swift   自分の振動・音での誤検知防止／自動ロック抑止
    Physics/BodyPhysics.swift CADisplayLink で毎フレーム身体を動かす
    Views/Face/               顔・目・口・感情記号・飛んでいく「!」
    Views/Screens/            ホーム・集中準備・睡眠・タスク・記録・設定・デバッグ
    Resources/Sounds/         鳴き声 WAV（Expo 版で生成したものをコピー）
```

**状態遷移の流れ（Expo 版と同じ）：**
センサー／タップ／声／デバッグ／集中画面 → `AliveEngine.dispatch(event)` → `AliveMachine.reduce`（純粋関数）→ `{ 新しい状態, effects[] }` → effects（振動・音・睡眠記録・起こされた回数）をサービスで実行。

---

## 動かし方（Mac）

必要なもの：Xcode 16 以降、iOS 17 以降の iPhone、[XcodeGen](https://github.com/yonaskolb/XcodeGen)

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
| 声で起こす | なし | **追加**（下記） |
| タスク型の名前 | `Task` | `TaskItem`（Swift の並行処理の `Task` と衝突するため） |
| 集中しない状態 | `focus: 'none'` | `FocusMode.off`（Optional の `.none` と紛らわしいため） |

### 声で起こす（チームで決めた方針）

- 設定で **ON にした人だけ**（初期値 OFF）。ON にしたときにマイクと音声認識の許可を求める。
- マイクを開くのは **「AL!VE が眠っている」かつ「アプリが前面」** のときだけ。起きた瞬間に止める。
- **端末内の音声認識だけ**を使う。端末が対応していなければ、声の機能は使わない（音声を外部に送らない）。録音は保存しない。
- 全文は使わず、「起きて」「終わったよ」「アライブ」などの決まった言葉が含まれるかだけを見る（`WakeWords.swift`）。
- 声で起こされると、怒らずに喜ぶ。「起こした回数」にも数えない。持ち上げて起こしたときとの対比が見せどころ。
- 眠っていてマイクが開いている間は、ホームに耳のアイコンを出す（聞いていることを隠さない）。

---

## 役割分担と担当ファイル

| 担当 | 主なファイル |
|---|---|
| A：コア・データ（リード） | `AliveMachine.swift` `Models.swift` `Config.swift` `Rewards.swift` `Feeding.swift` `Stats.swift` `AppStore.swift` `AliveEngine.swift` `TasksView` `RecordsView` `SettingsView` |
| B：センサー・物理 | `MotionClassifier.swift` `Orientation.swift` `SpringBody.swift` `MotionService.swift` `BodyPhysics.swift` `SelfMotionGuard.swift` |
| C：表現（顔・振動・音） | `Face.swift` `Views/Face/*` `HapticsService.swift` `AudioService.swift` `Theme.swift` `Resources/Sounds` |
| D：音声・集中セッション | `WakeWords.swift` `VoiceWakeService.swift` `FocusSession.swift` `FocusSetupView` `SessionView` `HomeView` |

担当どうしの約束は `AliveEvent`（入力）と `AliveEffect`（出力）の2つの型です。変えるときは全員に知らせてください。

---

## 未確認・やること

### 最初にやること
- [ ] Mac で `xcodegen generate` → ビルドを通す（アプリ層は未ビルドなので、コンパイルエラーが出る可能性があります）
- [ ] iPhone 実機で、机に置く → 眠る → 持ち上げる → 驚く・怒る → 置く → 安心、の流れを確認する

### 実機での確認が必要な項目（Expo 版から引き継ぎ）
- 持ち上げ・揺れ・設置のしきい値（`Config.swift` の `MotionConfig`）が実際の扱い方に合っているか
- Core Haptics の振動パターンの感じ方と、自分の振動による誤検知が起きないか
- 物理演算の向き：Core Motion の座標を画面座標に直す符号（`BodyPhysics.step`）が正しいか。傾けた方向と逆に顔が動くなら、`gx` `gy` `lx` `ly` の符号を見直す
- 声で起こす：誤反応の頻度、認識が途切れたときの再開、電池の減り方
- 60fps で動くか（物理の値が毎フレーム更新されるので、重ければ顔の描画を Canvas にまとめる）

### 今後の候補
- iOS 26 以降の端末では、音声認識を SpeechAnalyzer / SpeechTranscriber に置き換える（連続認識の再開処理が不要になる）
- Live Activities / Dynamic Island で、ロック画面に眠る AL!VE と残り時間を出す
- Core Haptics で眠っている間の「鼓動」を表現する
- アプリアイコン（Assets カタログ）の追加
- 機嫌・愛着度による反応の変化（値は保持しているが、反応にはまだ使っていない）
