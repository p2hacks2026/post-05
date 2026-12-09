# GitHub 利用ルール
 
チームで開発するための最低限のルールです。これだけは必ず守ってください。
![説明文](./Documents_Images/Githubの運用の基本.png)
 
---
 
## ルール1: ブランチは3種類
 
| ブランチ | 役割 | 直接 push |
|---|---|---|
| `main` | 完成版（提出・発表用） | ✕ 禁止 |
| `develop` | みんなの作業をまとめる場所 | ✕ 禁止 |
| `feature/○○` | 自分の作業用 | ○ OK |
 
**自分の作業は、必ず `feature/○○` ブランチで行います。**
 
ブランチ名は `feature/` のあとに、作業内容を英小文字とハイフンで書きます。
 
例: `feature/title-screen`、`feature/player-jump`
 
---
 
## ルール2: 作業の流れ
 
```
① develop を最新にする
② develop から自分のブランチを作る
③ 作業してコミット・push
④ プルリクエスト（PR）を出す（feature → develop）
⑤ リーダーが確認してマージ
```
 
コマンドで書くとこうなります。
 
```bash
# ① develop を最新にする
git switch develop
git pull
 
# ② 自分のブランチを作る
git switch -c feature/player-jump
 
# ③ 作業してコミット・push
git add .
git commit -m "プレイヤーのジャンプを追加"
git push -u origin feature/player-jump
```
 
④ GitHub の画面でプルリクエストを作ります。
**このとき、マージ先が `develop` になっていることを必ず確認してください。**（`main` ではありません）
 
---
 
## ルール3: マージはリーダーだけ
 
- `develop` と `main` へのマージは、**リーダーだけ**が行います。
- 自分のプルリクエストを自分でマージしないでください。
- リーダー:　いわた
 
---
 
## ルール4: これはやらない
 
- ❌ `main` や `develop` で直接作業する
- ❌ パスワードや APIキー などの秘密情報をコミットする
- ❌ `git push --force` を使う
- ❌ 他の人のブランチに勝手に push する
 
---
 
## 困ったときは
 
エラーが出た、間違えて push した、コンフリクト（衝突）が起きた、などの場合は、
**自分で直そうとせず、まずリーダーに相談してください。** 早めに言ってもらえれば、たいてい簡単に直せます。
 
