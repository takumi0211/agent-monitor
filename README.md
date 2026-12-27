# Agent 1.3

A native macOS menu bar monitor for Claude Code, Codex, and Antigravity. See active tasks, subagents, approvals, and goals at a glance. Local monitoring works without an AI account. Optional summaries use Codex CLI.

Claude Code、Codex、Antigravity の作業をメニューバーから見る macOS 15 以降向けのアプリです。5秒ごとにローカルの記録を確認します。

![Agent showing a fictional release team](docs/team.png)

*Sample data / 画像は架空のチームです。*

## Build and run

macOS 15+ and Xcode 16+ or matching Command Line Tools. No package manager or API key is required for monitoring.

```sh
git clone https://github.com/takumi0211/agent-monitor.git
cd agent-monitor
bash build.sh
open build/Agent.app
```

メニューバーの丸いアイコンから開きます。ローカルでビルドしたアプリはアドホック署名されます。必要に応じて `build/Agent.app` を `~/Applications` にコピーできます。

## 操作

- 通常は稼働数を表示します。入力や承認待ちがあると「!」と待ち件数に変わります。承認操作は元のアプリで行います。
- Team は選択した親の直属の担当です。右上の親タスク名からチームを変更できます。All は取得したタスク全体、Live は実行中と待機中、Waiting は入力・承認待ちです。
- 親子関係があるときは中央の親から子へ枝が伸びます。稼働中は緑、待ちは琥珀、チェックは完了、白抜きは休止または不明です。図は最大26件で待ちと稼働を優先し、全員を右の一覧で確認できます。親が記録されていないセッションは All から選べます。
- 枝や行を選ぶと左が詳細に切り替わります。Back か再選択で戻ります。子を持つ担当は View subagents でそのチームを開けます。Open は Codex スレッドや実行中の親端末、Claude アプリに移動します。ウィンドウを一意に識別できない場合はアプリ単位です。終了した CLI には戻れないことがあります。
- タスクを右クリックして Edit name & goal で手動設定します。Use automatic summary で手動設定を解除します。変更した欄だけが手動設定になります。ゴールは手動設定、直接報告、自動要約の順に優先します。
- メニューバーを右クリックして要約のオン・オフや終了を選べます。

## Antigravity

Desktop と CLI のローカル索引を読み取り専用で確認します。履歴の重複は会話 ID で除き、Activity は共通の1行、タスクには Desktop / CLI を表示します。直近24時間と各保存先の最新3件が対象です。待機フラグや親 ID は記録がある場合に使用します。ステップの時刻から推定した活動時間や出力数は概算です。具体的な待ち理由・ツール名・CLIの端末は特定できない場合があります。Luna は会話本文を読まずタイトルから要約します。報告ツールは --provider agy に対応します。

## Luna summaries

初期設定はオフです。右上の ⓘ から有効にできます。以前に保存した設定は引き継ぎます。新しく検出した作業、実行中や入力待ちのタスクを対象に、初回と要約入力の変化時に Codex CLI の gpt-6-luna を呼び出します。再実行は担当ごとに最短5分、最大20件をまとめます。手動または直接報告のゴールがある場合は呼び出しません。CLI の認証と利用枠を使います。自動要約は誤る場合があります。判定や承認は実行しません。タスク名と依頼抜粋のマスク後の内容が同じなら、ログやツール名が変わっても再要約しません。失敗時は最長1時間まで再試行間隔を延ばします。

タスク名、依頼冒頭の抜粋（各最大320文字）、直近のツール名を Codex CLI に渡します。URL、メール、パス、鍵らしい文字列を簡易マスクしますが機密の除去は保証できません。機密を扱う際は事前に Luna summaries をオフにしてください。進行中の呼び出しは取り消されません。会話全文やツール出力の送信は行いません。要約結果はユーザー設定にキャッシュします。CLI は一時ディレクトリで read-only、ephemeral、ユーザー設定・シェル・アプリ・フック・Web 検索を無効にして起動します。

## ローカル報告

同梱の agent-report は、自分のタスクの役割や待ち理由を直接通知できます。外部サーバーや常駐リスナーは不要です。既存の Claude Code や Codex のフックは変更していません。

```sh
~/Applications/Agent.app/Contents/MacOS/agent-report --help
~/Applications/Agent.app/Contents/MacOS/agent-report --provider codex --goal "全テストを通す" --state running
```

Codex は CODEX_THREAD_ID が必要です。明示する場合は --id でセッション UUID を指定します。--parent codex:UUID または --parent claude:UUID で別プロバイダの親にも関連付けできます。報告は ~/Library/Application Support/Agent/Reports に保存され、監視対象にある UUID にのみ反映します。状態・ツール・理由はそれぞれ最長120秒有効です。実行中の通常出力では消えません。新しいターンやログ上の待機・終了を優先します。名前、親、ゴールは保持します。

## 表示の限界

IDがなく解決を対応付けられない承認はターン終了まで残ることがあります。未完了のツールがある場合、無更新でも Claude の子は最長10分、Codex は最長1時間、稼働中と推定します。Antigravity の待機は最長24時間とし、読み取り失敗時は前回の記録と警告を表示します。

~/.claude/sessions と projects、~/.codex/state_5.sqlite と sessions のローカル履歴を読みます。直近24時間が中心で、Codex は最大64スレッド、Claude のネイティブな子はメタデータのある第1階層を対象にします。巨大ログの読取範囲、未記録の承認、書き込みの遅延、形式変更や異常終了で欠落や誤判定があり得ます。独立して起動された CLI の親は直接報告がない限り推測しません。

OUTPUT / MIN は稼働中の直近60秒間の出力トークン数の目安です。≥ は取得可能分、— は不明。Activity は過去1時間のタスク区間を重複を除いて表示し、待ち時間も含み得ます。

## Tests

```sh
bash test.sh          # synthetic fixtures
bash test.sh --local  # also check local sessions (requires at least one)
```

実ログ、報告ファイル、要約キャッシュは個人情報を含む可能性があります。Issue には架空のデータで再現した手順を添えてください。ビルド後に `build/Agent.app/Contents/MacOS/Agent --capture` を実行するとサンプル画面を preview.png に保存します。

## License

[MIT](LICENSE) © 2026 takumi0211. Provider icons are from [CodexBar](Assets/provenance.json) under its [MIT license](Assets/CodexBar-LICENSE). Product names and trademarks belong to their respective owners. This is an independent project.
