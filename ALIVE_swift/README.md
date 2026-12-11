# AL!VE（Swift 版）— スマートフォンに、生命を。

「集中に寄り添うペットアプリ」AL!VE の iOS アプリです（Swift / SwiftUI）。
AL!VE がスマホの中で眠ることで、ユーザがスマホを触らずにタスクへ集中できるよう促します。

- 仕様の正はチームの仕様書（`AL!VE_仕様書`）です。このファイルには、アプリの構成と開発の進め方をまとめます。
- 必要なもの：Xcode 26 以降、iOS 26 以降の iPhone（名前の聞き取りに SpeechAnalyzer を使うため）。

---

## できること

| 機能 | 内容 |
|---|---|
| スタート画面 | ユーザのニックネーム（8文字まで。みんなで作業するときに近くの人の画面に出る）を入れ、3つの顔から AL!VE を選び（「どの子と過ごしますか？」）、AL!VE の名前（8文字まで）・読み方を登録し、眠っている AL!VE を名前で呼んで起こすと始まる（呼ばずに始めることもできる） |
| 基本画面 | 画面いっぱいの AL!VE の顔。置いて5秒で眠そう、さらに5秒で浅い眠り、3分で深い眠りに移る。喜び・怒りなどの感情がある |
| 触る | タップ、連続タップ、なでる、目・口を触る |
| 動かす | 持ち上げる、揺らす（弱く・強く。手に持っている間だけ）、傾ける、回す。置いてある間の一瞬の揺れ（机の振動など）には反応しない。顔は仮想的な身体として重力や揺れについてくる |
| 名前を呼ぶ | 前面にある間はマイクを開き、名前を聞き分ける。寝ていれば浅い眠りでも深い眠りでも1回で起き、目が開いてから喜ぶ |
| 寝息・いびき・寝返り | 浅い眠りは寝息、深い眠りはいびきとよだれ。音と顔の呼吸を同じ周期で動かす |
| 表情パーツ | スタート画面で、3つの候補から顔を選ぶ（選び直しはない）。① すべてランダム（目19種類を左右別々・口14種類・眉と鼻はある／なし・アクセサリー16種類は半々。メガネのときは眉なし）、② 左右の目がそろった顔（ほかはランダム）、③ テンプレ顔（耳などの付いた完成した顔、23種類。アクセサリーなし）。テンプレ顔とアクセサリーはチームの投票で選んだ下書きで、色はない。目・口のうち9種類ずつは、チームの Figma「片目・口まとめ」の部品。目と口の配置は白銀比（目と目の間隔 : 目から口まで ＝ √2 : 1、Figma の顔の見本と同じ） |
| 今日の睡眠画面 | 下からスワイプで開く。過去12時間を、起きている（オレンジ）・寝ている（水色）・みんなで寝ている（緑。みんなで作業していて仲間も全員寝ていた時間）・閉じている（グレー）のドーナツで見せ、起こした時刻にアイコンを付ける。合計は輪とは別に、その日の0時から今までを数える（「『名前』が今日寝た時間」と、みんなで寝た時間があれば「今日みんなで集中した時間」。0時で0に戻る） |
| 設定画面 | 上からスワイプで開く。鳴き声・寝息・いびきと、振動の ON / OFF。ニックネームと「近くの AL!VE を探す」 |
| みんなで作業 | 「近くの AL!VE を探す」を ON にすると、AL!VE は起きたまま顔の横で2つの輪を回し、きょろきょろと仲間を探す（この間は何にも反応しない）。1m以内で ON にしている人のニックネームと AL!VE の名前が顔のまわりに浮かび（近い順に4人まで）、お互いに相手の名前をタップすると、輪が絡み合って鎖になり、喜んでつながる（自分を含めて4人まで。3人目からは、仲間の誰か1人とタップし合えば全員とつながる）。全員が机に置くとそろって眠り（寝息の周期・深い眠りに移る時刻も同じ）、誰かが持ち上げる・抜けると全員が飛び起きて「『名前』が起きたようだ…」と出る。名前・なでるで起こした（作業を終えた）ときは、仲間は眠ったままで「「ニックネーム」が作業を終えたようだ…」とだけ出る |

聞き取りはすべて端末の中で行い、音声や記録を外部に送りません。みんなで作業する機能も、近くの iPhone どうしで直接やりとりし、サーバは使いません。

---

## 構成

```
ALIVE_swift/
  project.yml                 XcodeGen の設定（.xcodeproj はここから生成する）
  Packages/AliveCore/         ロジック層（Foundation のみ。Mac / Linux で単体テストできる）
    Sources/AliveCore/
      Models.swift            状態・イベント・効果などの型
      Config.swift            しきい値・時間・物理のパラメータ（調整はここ）
      AliveMachine.swift      感情 × 睡眠 の状態遷移（reducer）
      Face.swift              状態 → 表情・記号・色の意味
      FaceLook.swift          表情パーツの種類（左右の目・眉・鼻・口・テンプレ顔・アクセサリー）と、スタート画面の3つの候補
      MotionClassifier.swift  センサー値 → 持ち上げ・揺れ・設置などの推定
      Orientation.swift       端末の向き → AL!VE が起き直る向き
      SpringBody.swift        仮想的な身体（バネ・ダンパー・ひねり・目を回す）
      SleepLog.swift          過ごし方（起きている・寝ている・閉じている）と起こされた時刻の記録
      SleepDonut.swift        今日の睡眠画面のドーナツの並べ方（閉じた時間を縮める計算）
      CallName.swift          呼び名と、聞こえた言葉に名前が含まれるかの判定（読み＝ローマ字で比べる）
      Flock.swift             みんなで作業：送り合うメッセージ、そろって眠る予定の決め方、時計のずれの測り方
      Pairing.swift           みんなで作業：浮かべる名前と、お互いにタップしてつながる決まり
    Tests/AliveCoreTests/     単体テスト（XCTest）
  ALIVE/                      iOS アプリ層
    App/ALIVEApp.swift        エントリポイント
    App/Theme.swift           色
    Stores/AppStore.swift     保存する設定・名前・顔の見た目・睡眠の記録（JSON ファイル）
    Stores/AliveEngine.swift  dispatch・TICK・効果の実行・前面/背面の切り替え・みんなで作業（予定を配る・飛び起きる）
    Services/                 端末機能
      MotionService.swift     Core Motion（判定と物理で CMMotionManager を共有）
      HapticsService.swift    Core Haptics（強さ・鋭さ・持続を設計）
      AudioService.swift      鳴き声の再生・オーディオセッション
      SleepSoundService.swift 寝息・いびきのくり返し再生（顔の呼吸と同じ周期）
      VoiceService.swift      名前の聞き取り（SpeechAnalyzer。前面にある間はマイクを開き、声がした区間だけ文字にする）
      NameReading.swift       日本語 → 読み（ローマ字）。漢字・かなの表記ゆれをそろえる
      GroupService.swift      みんなで作業の通信（MultipeerConnectivity でつながり、UWB の Nearby Interaction で距離を測って、1m 以内の相手にだけ名前を送る）
      SelfMotionGuard.swift   自分の振動・音での誤検知防止／自動ロック抑止
    Physics/BodyPhysics.swift CADisplayLink で毎フレーム身体を動かす
    Views/Face/               顔（AliveFaceView）・目・口・眉と鼻・感情記号・仲間を探す輪と鎖（LinkRingsView）・テンプレ顔の飾りとアクセサリーの絵（FaceDecorArt.swift）。FigmaParts*.swift は Figma の部品（FigmaPartsData.swift は Figma から自動生成）
    Views/RootView.swift      画面遷移（スワイプで設定画面・今日の睡眠画面を重ねる。向きは顔に合わせる）
    Views/Screens/            スタート画面・基本画面・設定画面・今日の睡眠画面・起こした時刻のアイコン・浮かぶ名前
    Resources/Sounds/         鳴き声・寝息・いびきの WAV
    Assets.xcassets/          アプリのアイコン
    Info.plist                自動で作る Info.plist に足す項目（暗号化の申告、Bonjour のサービス名）
```

**状態遷移の流れ：**
センサー／タップ／名前の呼びかけ → `AliveEngine.dispatch(event)` → `AliveMachine.reduce`（純粋関数）→ `{ 新しい状態, effects[] }` → effects（振動・音）をサービスで実行。

---

## 動かし方（Mac）

[XcodeGen](https://github.com/yonaskolb/XcodeGen) を使います。

```bash
brew install xcodegen
cd ALIVE_swift
xcodegen generate        # ALIVE.xcodeproj を生成
open ALIVE.xcodeproj
```

1. ターゲット ALIVE の「Signing & Capabilities」で自分の Team を選ぶ（`project.yml` には書かない）。
2. 自分の Team で端末に入れるときは、Bundle Identifier を自分用に変える（初期値は App Store 用の `com.oishiishumai.alive`。この変更はコミットしない）。
3. iPhone をつないで Run。

`.xcodeproj` は Git に入れません。ファイルを追加・移動したら `xcodegen generate` をやり直してください。

### ロジック層だけテストする（Mac / Linux / Windows の WSL）

```bash
cd Packages/AliveCore
swift test
```

Mac がないメンバーも、Swift を入れればロジックの変更とテストができます。
develop・main への PR では、GitHub Actions（`.github/workflows/ci.yml`）がテストとシミュレータ向けのビルドを行います。

### App Store に出す

- 出すたびに `project.yml` の `MARKETING_VERSION`（見える番号）か `CURRENT_PROJECT_VERSION`（ビルド番号）を上げる。
- Xcode で Team を選び、Product > Archive → Distribute App で App Store Connect にアップロードする。

---

## 役割分担と担当ファイル

| 担当 | 主なファイル |
|---|---|
| A：コア・データ（リード） | `AliveMachine.swift` `Models.swift` `Config.swift` `AppStore.swift` `AliveEngine.swift` `SettingsView` |
| B：センサー・物理 | `MotionClassifier.swift` `Orientation.swift` `SpringBody.swift` `MotionService.swift` `BodyPhysics.swift` `SelfMotionGuard.swift` |
| C：表現（顔・振動・音） | `Face.swift` `FaceLook.swift` `Views/Face/*` `HapticsService.swift` `AudioService.swift` `SleepSoundService.swift` `Theme.swift` `Resources/Sounds` |
| D：画面 | `HomeView` `RootView` `SleepTodayView` `OnboardingView` `WakeIcon` |

担当どうしの約束は `AliveEvent`（入力）と `AliveEffect`（出力）の2つの型です。変えるときは全員に知らせてください。

---

## 未確認・やること

### 実機での確認が必要な項目
- 持ち上げ・揺れ・設置のしきい値（`Config.swift` の `MotionConfig`）が実際の扱い方に合っているか
- 振動パターンの感じ方と、自分の振動・音による誤検知が起きないか
- 物理演算の向き：傾けた方向と逆に顔が動くなら、`BodyPhysics.step` の `gx` `gy` `lx` `ly` の符号を見直す
- 60fps で動くか（重ければ顔の描画を Canvas にまとめる）
- 名前の聞き取りやすさと、聞き違いの許し具合（`NameMatcher.allowedErrors`）。関係ない言葉や、AL!VE 自身の鳴き声・寝息・いびきで起きてしまわないか
- SpeechAnalyzer が、マイクの許可のほかに音声認識の許可も求めるか
- マイクを開いたままでの電池の減り方（Xcode の Energy ゲージ）
- 回した画面（横向き・逆さ）の上で、設定画面のトグルが押せるか
- みんなで作業：1m 以内に入ったときだけ名前が浮かぶか（`Flock.introDistance`）、お互いにタップしてつながるか、そろって眠る・飛び起きるか、離したときに切れないか。UWB は実機でしか動かないので2台以上で確かめる（シミュレータでは、開発中のビルドの設定画面にある「距離を確かめずに名前を出す」を ON にする）

### 仕様書にあって未実装のもの
- 起動直後の状態（インタラクション52・53、状態遷移図の「0. 起動直後」）。作るかどうかをチームで確認中
- テスト項目（仕様書のシートがまだ空）
- 添い寝機能（2台の AL!VE を並べて寄り添って眠る）。机に並べた iPhone どうしの左右が分からない（UWB でも分かるのは距離だけ）ため、代わりに「みんなで作業」を作った

### 仕様書と違う形で作ったもの・仕様書にない演出（チームで確認）
- 眉と鼻は「ある／ない」もランダム。Figma の部品の顔（目と口だけ）にも眉・鼻が付くことがある
- 目・口の種類は、コードで描いた種類（目10・口5）と Figma の部品（目9・口9）を合わせた中から選ぶ
- Figma の目の E11（片目細め）・E12（片目うっすら）は使っていない
- 眠っている状態からの反応を、仕様書より単純にした。「寝起き」の状態はなく、起きたらすぐ通常。名前を呼ぶと1回で起きて喜ぶ（深い眠りでも）。持ち上げると、いつでも驚いて怒る。寝ているときにタップすると、起きずにもぞもぞと小さく振動する。なでると、なで終わってから、名前と同じく目が開いて喜んで起きる。起きているときは、なでられている間は気持ちよさそうにし、なで終わったら喜ぶ。強く揺らす（混乱）は、意図して振り続けたときだけ（置いたときの一度の衝撃では出ない）。眠そうなときは、傾ける以外のどの入力でも眠気が覚める（ゆりかご・なでると眠る、はない）。置いて5秒で眠そう、さらに5秒で眠る
- 浅い眠りでも寝息を流す（状態遷移図の「睡眠中はいびき以外の音を出さない」と食い違う）
- 寝ているときに回されて目を回すと起きる
- 画面を開くと AL!VE が押されてずれ、画面を見つめる。画面は揺れながら出てくる
- 深い眠りでは、口の端からよだれを垂らす（この口だけは口の種類によらず全員同じ）
- 今日の睡眠画面は、閉じている時間を省いた表示から始まり、中心に今日（0時から）寝た時間（12時間の表示では今の時刻）を出す
- みんなで作業（仕様書の添い寝の代わり）。設定画面のトグルで始める。全員が置いてから5秒でそろってあくびし、さらに5秒でそろって眠る
