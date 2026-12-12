# AURELIA for iOS (IPA)

AURELIA（https://aurelia-eight-tawny.vercel.app/）の iPhone / iPad 向けネイティブシェル。
編集機能は本番 Web アプリそのもので、サイトを更新すればアプリ側にも自動で反映される
（Android 版 TWA と同じ方式）。ネイティブ側は全画面表示、ログイン・プロジェクトの保持、
素材取り込みのファイルピッカー、書き出し動画の共有シートを担当する。

- Bundle ID: `app.aurelia.editor`
- 最小 OS: iOS 16.0
- バージョン: 1.0.3

## 配布方式（重要）

この IPA は**未署名**で配布する。日本では代替アプリマーケットプレイス
（AltStore PAL など）が使えるようになったが、ウェブサイトから IPA を直接
ダウンロードしてそのままインストールする方式は日本では認められておらず
（直接 Web 配布は EU のみ）、AltStore PAL で配る場合も有料の
Apple Developer Program 加入と Apple の公証が必要になる。

そこで現実的な無料ルートとして、未署名 IPA をダウンロードしてもらい、
利用者自身の Apple ID で署名して入れる方式にする。

### 利用者のインストール手順（日本）

> **2026-12-12 時点の注意:** iPhone だけで完結する Remote AltServer 方式に必要な
> LocalDevVPN は 2026-12-10 に App Store から削除され、AltStore PAL のカタログにも
> 無いことを確認済み。そのため当面は下記の PC（Windows / Mac）経由が本線。
> PC が無い場合は Safari でサイトを開き「ホーム画面に追加」すると全画面で
> アプリ風に使え、7 日制限もない。

1. [altstore.io](https://altstore.io) から **AltStore PAL** をインストールする
   （日本リージョンの Apple Account + 日本国内 + iOS 26.2 以降。設定で許可が必要）。
2. AltStore PAL の中から **AltStore Classic** をインストールする
   （公証済みなので期限なし。Classic 本体は 3 アプリ制限の対象外）。
3. PC に [altstore.io](https://altstore.io) から **AltServer** をインストールして起動する。
   Windows では Apple 公式サイト版の iTunes と iCloud も必要
   （Microsoft Store 版では動かない）。iPhone を USB でつないで
   「このコンピュータを信頼」をタップし、iTunes で Wi-Fi 同期をオンにしておくと
   次回からケーブルなしで Refresh できる。PC と iPhone は同じ Wi-Fi に接続する。
4. Classic の「ソース」に `https://aurelia-eight-tawny.vercel.app/download/altstore-source.json`
   を追加するか、サイトから `aurelia.ipa` をダウンロードして Classic で開く。
5. 自分の Apple ID でサインインしてインストールする。
   初回は「設定 → プライバシーとセキュリティ → デベロッパモード」を有効化し、
   「設定 → 一般 → VPN とデバイス管理」で自分の Apple ID を信頼する。

### 無料 Apple ID の制限

- 署名の有効期限は **7 日**。期限前に AltStore Classic で Refresh すれば延長できる
  （同じ Wi-Fi / VPN 接続が必要）。
- この方式で同時に入れられるアプリは **3 つまで**（Classic 本体は除く）。
- 有料 Apple Developer Program（年 99 ドル）に加入している Apple ID なら
  期限は 1 年・上限も大幅に緩和される。将来 PAL / App Store 配布に切り替える場合も
  このプロジェクトをそのまま署名・公証に回せる。

### 既知の制限

- Google ログインは ASWebAuthenticationSession（システムブラウザ）で開く。
  Supabase の authorize URL への遷移をネイティブ側で横取りし、
  `redirect_to` を `aurelia://auth-callback` に書き換えて受け取るため、
  Supabase ダッシュボード（Authentication → URL Configuration →
  Redirect URLs）に `aurelia://auth-callback` の登録が必要。
  未登録だと Site URL にフォールバックしてアプリに戻らない。
- 書き出し動画は共有シート経由で保存する（写真ライブラリへの保存も選択可能）。

## ビルド

ローカルに Mac がなくても、GitHub Actions の macOS ランナーでビルドできる。

1. このフォルダを GitHub リポジトリとして push する。
2. Actions タブ →「Build unsigned IPA」→ Run workflow。
3. 完了後、アーティファクト `AURELIA-unsigned-ipa` から `AURELIA.ipa` を取得する。
   `v1.0.0` のようなタグを push すると Release にも添付される。

Mac がある場合は XcodeGen でプロジェクトを生成して通常通りビルドできる。

```sh
brew install xcodegen
xcodegen generate
open AURELIA.xcodeproj
```

## サイトへの配置（ビルド後）

IPA ができたら本番サイト側に以下を配置して公開する。

- `download/aurelia.ipa` … ビルドした IPA そのもの
- `download/altstore-source.json` … `altstore-source.json` の `size` を
  IPA の実バイト数に更新したもの
- `download/aurelia-icon.png` … アイコン（1024px）
- トップページ等に iPhone 向けダウンロード導線と上記手順へのリンクを追加
