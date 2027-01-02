# Meltype for iOS（実験版）

Meltype の共通部分 (`src/Meltype.Core`) を .NET NativeAOT で組み込み、ローマ字入力での日英自動判別・ライブ変換を行う iOS / iPadOS のカスタムキーボード (Keyboard Extension) です。かな漢字変換は、Windows・Mac・Linux・Android 版と同じ `MeltCore` と `meltype.dic` を使います。加えて、実験的機能として `zenz-v3.2-xsmall` と `llama.cpp` による端末内 Zenzai を同梱し、設定で ON にしたときだけ使います (既定 OFF)。12 キー・フリック入力は対象外です。

## できること

- **配列**: 日本語 QWERTY (日英自動判別 + `ー` `、` `。` 専用キー)、英字 QWERTY、数字・記号 (2 ページ)
- **モード切替・文節調整**: `あa` キーまたは空白キーの上下スワイプで日本語 ⇔ 英数を切替。空白キーの長押し + 左右ドラッグでカーソル移動 / 入力中と変換中の文節区切りを伸縮
- **変換・候補バー**: 候補バーの左に打ったローマ字を表示し、候補バーからの予測・変換候補タップ確定、非同期変換通知 (`meltype_set_conversion_ready`) 対応。変換候補には全角・半角のカタカナと英語表記を常に含め、iOS の辞書 (`UILexicon` のよく使う項目・連絡先・共通の語) も参照する
- **端末内 Zenzai (実験的・既定 OFF)**: コンテナアプリの設定で ON にすると、`zenz-v3.2-xsmall` (約 20 MB) を `llama.cpp` でキーボード拡張のプロセス内で動かし、文脈を見て変換する。通信はせず、モデルはキーボード拡張に同梱する。キーボードの「フルアクセスを許可」が必要で、メモリに余裕のある端末向け。起動時に空きメモリが足りないときや、使えない環境では辞書 (MeltCore) だけで変換する
- **入力欄の保護**: パスワード欄・メール欄・数値欄の自動判別 (`ImeTrait`) とパススルー入力
- **設定・ユーザー辞書**: コンテナアプリからライブ変換・予測変換・候補バーのローマ字表記 (表示しない / ローマ字 / 変換前)・空白キーの長押し時間と左右ドラッグの感度・便利変換 (敬語・短縮語・計算式)・記号とスペース・打鍵数とログ・触覚フィードバックを変更し、PC 版・Android 版と共通形式の `userdict.txt` を編集 (ローマ字読みの自動ひらがな変換つき)
- **テーマと着せ替え**: 実際のキーボードを使ったプレビューと、光るキーを直接ドラッグアンドドロップするキー配置編集、背景 (単色・グラデーション・画像・表示領域のトリムと 0〜100% の明るさ)、英数字キーとそれ以外のキーの背景・文字・枠線の色と表示、キーポップアップの色と大きさ、変換候補の文字色、キーボードの高さとキーの間隔、キーの配置 (日本語・英語・記号・記号2 の配列ごとに別々に、シフト、アルファベット/記号/キーボード切り替え、記号ページの `123` `#+=`、`、` `。`、確定・改行、一字削除、絵文字の表示と位置を実際のキーボード上でドラッグアンドドロップで変更) をテーマとして変更。テーマに名前を付けて保存し、ホームに横並びで表示する一覧 (横スクロール・大きめのキーボードのサムネイル) からタップで反映 (適用中のテーマは光って表示)、三本点メニューからテーマ全体の編集・削除、右端の追加ボタンから新しいテーマの追加
- **絵文字**: Unicode Emoji 18 の一覧を種類別に網羅
- **通信なし**: ネットワーク通信は行わず、設定・学習データ・ユーザー辞書は端末内 (App Groups コンテナまたは Extension 領域) にのみ保存します

## ディレクトリ構成

| パス | 役割 |
| --- | --- |
| `MeltypeCoreKit/` | Core C ABI ブリッジ・JSON プロトコル・`UITextDocumentProxy` アダプタ・キー配列・単体テスト |
| `MeltypeApp/` | セットアップ案内・設定・ユーザー辞書編集を行うコンテナアプリ (SwiftUI) |
| `MeltypeKeyboard/` | `UIInputViewController` ベースのカスタムキーボード拡張 |
| `tools/build-meltype-native.sh` | Core を NativeAOT で XCFramework (`Frameworks/MeltypeNative.xcframework`) にするスクリプト |
| `project.yml` | XcodeGen のプロジェクト定義 |

## ビルドとテスト

必要なものは macOS、Xcode 16 以降、.NET 11 SDK、Python 3、Git です。Xcode プロジェクトの生成には [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) を使います。

```bash
# 1. 変換辞書 meltype.dic を用意する (native/mozc/README.md)
python3 native/mozc/build-dictionary.py

# 2. Swift 単体テスト (macOS ホスト向けの Core をビルドしてから)
bash ios/tools/build-meltype-native.sh --host
swift test --package-path ios/MeltypeCoreKit

# 3. 端末内 Zenzai のモデルと llama.cpp の静的ライブラリを用意する (macOS / Xcode / CMake)
bash ios/tools/fetch-zenz-xsmall.sh
bash ios/tools/build-llama-ios.sh

# 4. iOS 向け Core の XCFramework を作る
bash ios/tools/build-meltype-native.sh --ios

# 5. Xcode プロジェクトを生成してシミュレータ向けにビルドする
(cd ios && xcodegen generate)
xcodebuild -project ios/Meltype.xcodeproj \
  -scheme MeltypeApp \
  -sdk iphonesimulator \
  -configuration Release \
  CODE_SIGNING_ALLOWED=NO \
  build
```

`swift test` では `MeltypeCoreKitTests` が JSON プロトコル・アダプタ・キー配列・設定の読み書きを確かめます。実物の Core との結合テストは次のように実行します (ビルドした辞書を `MELTYPE_DIC` で渡します)。

```bash
MELTYPE_NATIVE_LIB="$PWD/ios/build/host-osx-arm64/MeltypeNative.dylib" \
  MELTYPE_DIC="$PWD/native/dictionary/meltype.dic" \
  swift run --package-path ios/MeltypeCoreKit MeltypeCoreSmokeRunner
```

実機に入れるときは Xcode で `MeltypeApp` を選び、自分の開発チームで署名してインストールします。App Groups の識別子は `ios/MeltypeCoreKit/Sources/MeltypeCoreKit/CoreConfig.swift` と entitlements にあります。自分のチームで App Groups を使えない場合は、App Groups の設定を外すと設定・ユーザー辞書はコンテナアプリとキーボードで別々になります (キーボード単体では動きます)。

## 仕組み

- キー・キャレットの前後の文字・入力欄の種類 (traits) を `ImeEvent` の JSON にして `meltype_ime_handle` に渡し、返ってきた `ImeOutput` の JSON (`commits`・`view`・`state`) を入力欄に反映します。プロトコルは `src/Meltype.Core/Ime/ImeProtocol.cs` と `ImeJson.swift` が対応します。
- Core の初期化は `src/Meltype.Core.CApi/Exports.cs` の `meltype_init` を使います。`MELTYPE_DATA_DIR` を App Groups コンテナ (フルアクセスがないときは Extension の Application Support) に向け、同梱の `meltype.dic` を置いたフォルダーを渡します。端末内 Zenzai を ON にしたときは、キーボード拡張が `zenzai/model.gguf` を llama.cpp で読み、同じプロセス内に `/completion` のローカルサーバーを立てて `MELTYPE_ZENZAI_ENDPOINT` で Core に渡します。Core は別プロセスを起動せず、その URL に HTTP で推論を頼みます。
- `MeltypeKeyboard` は `MeltypeApp.app/Frameworks/MeltypeNative.framework` を `dlopen` で読み込みます。キーボード拡張のメモリ上限に収めるため、NativeAOT はサイズ優先・`InvariantGlobalization`・GC のヒープ上限つきでビルドし、辞書は `SystemDictionary` が mmap で読みます。
- 初期実装の画面・配列・操作は [shiromenya/Meltype-iOS](https://github.com/shiromenya/Meltype-iOS) の実験的試作 ([Issue #2619](https://github.com/meltype/Meltype/issues/2619)) を土台に、2.0.0 の Core (MeltCore + `meltype.dic`) に合わせて更新しています。

## ライセンス

GPL-3.0-or-later (詳細はリポジトリの [LICENSE](../LICENSE) を参照)。同梱する Mozc / Mozc-UT の通知は `native/mozc/MOZC-LICENSE.txt`・`native/mozc/MOZC-UT-NOTICE.txt` とリポジトリの `THIRD-PARTY-NOTICES.md` にあります。端末内 Zenzai の `llama.cpp` (MIT) と `zenz-v3.2-xsmall` (CC BY-SA 4.0) のライセンス・通知は、キーボード拡張の `zenzai/LICENSE-llama.cpp.txt`・`zenzai/LICENSE-zenz.txt`・`zenzai/ZENZAI-NOTICE.txt` に同梱します。
