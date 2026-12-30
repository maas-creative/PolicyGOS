# PolicyGos のコード品質検査

## 構成

PolicyGos では AEL 0.2.0 によるアーキテクチャ検査と、静的検査・テスト・ビルドをローカルと GitHub Actions の両方で実行します。

- ローカルでは `.githooks/pre-commit` がステージ済みの内容を一時ディレクトリに展開し、`pnpm install --frozen-lockfile` の後に `scripts/quality-gate.sh` を実行します。
- GitHub Actions では `.github/workflows/quality.yml` の **AEL and project checks** が PR と `main` への push で同じスクリプトを実行し、`ael diff` の結果をジョブサマリーに記録します。

`scripts/quality-gate.sh` の実行順は次のとおりです。

1. `ael check --strict`（AEL 0.2.0 であることを確認）
2. `pnpm run lint`（ESLint）
3. `pnpm run build`（全ワークスペースの本番ビルド）
4. `pnpm run type-check`（全ワークスペースの TypeScript 型検査）
5. LLM 系資格情報を空にした `pnpm test`（Vitest と `node --test`）

ワークスペースパッケージの `exports` は `dist` 配下のビルド済み宣言を参照します。クリーンチェックアウトでは先に宣言を生成する必要があるため、`pnpm check` と同じく型検査とテストの前にビルドします。

Playwright の E2E テストは `pnpm check` で実行します。Python OCR サービスのテストは `.github/workflows/ci.yml` の `python` ジョブが pytest で実行します。AEL 0.2.0 は Apple Silicon 版の npm パッケージを公開レジストリから取得できないため、ネイティブバイナリを導入してください。

## ローカル導入

Node.js 24（`package.json` の `engines` は `>=22.22`）と pnpm 11.9.0、AEL 0.2.0 を使います。AEL は [v0.2.0 リリース](https://github.com/0xff-ai/ael/releases/tag/v0.2.0) から導入してください。フックは `/opt/homebrew/bin/ael` があればそのバイナリを使います。配置先が異なる場合は `AEL_BIN` に絶対パスを指定してください。

クローンごとに一度だけ次を実行します。

```sh
git config --local core.hooksPath .githooks
```

既存のフックディスパッチャがある場合は、`scripts/quality-gate.sh` の呼び出しをそこへ組み込みます。

この Mac では容量の大きい作業を内蔵ディスクに置かないため、Git を実行するシェルで一時ファイルと pnpm のストア・キャッシュを `/Volumes/UNTITLED` 配下へ向けます。

```sh
export TMPDIR=/Volumes/UNTITLED/Storage/Caches/tmp
export pnpm_config_store_dir=/Volumes/UNTITLED/Storage/Caches/pnpm/store
export pnpm_config_cache_dir=/Volumes/UNTITLED/Storage/Caches/pnpm/cache
mkdir -p "$TMPDIR" "$pnpm_config_store_dir" "$pnpm_config_cache_dir"
```

フックはステージ済みのツリーだけを一時スナップショットへ展開して検査します。`git add` していない変更は検査対象になりません。意図した仕様・ロック更新を確認した後は `git -c ael.architect=true commit` で承認します。AEL は未承認の `.ael/` 変更を `model/readonly-spec` で拒否し、`ael lock` はシグネチャ・検証器バインディングの差分を報告します。

## GitHub ブランチ保護

`main` に次のブランチ保護を設定します。少なくとも必須ステータスチェックに GitHub Actions のチェック名 **AEL and project checks** を指定してください。

1. Pull Request を必須にし、1 名以上の承認と Code Owner レビューを要求する。
2. 新しいコミット後に古い承認を失効させる（Dismiss stale approvals）。
3. マージ前にブランチを最新の `main` に追従させる（Require branches to be up to date）。
4. 管理者にもルールを適用し、force push とブランチ削除を禁止する。
5. 必須ステータスチェックに **AEL and project checks** を指定する。

`.github/CODEOWNERS` は `/.ael/`、`/.github/`、`/.githooks/`、`/scripts/quality-gate.sh`、`/package.json`、`/pnpm-lock.yaml` をメンテナ `@ukyonagata0105` のレビュー対象にします。Code Owner レビューを有効にするため、このファイルを `main` に載せた後に保護設定を適用します。

CI は `--yes` を指定して提案された仕様で検査し、マージベースに対する `ael diff` をジョブサマリーに記録します。仕様、ロックファイル、検査手順を変更した場合は Code Owner がレビューします。

参考: [ブランチ保護設定](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches) / [CODEOWNERS](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners)

## 検査内容

`.ael/` は次の8つの責務を宣言します。

- `policy_schema`: `PolicyDataset v1` のスキーマ・参照整合性・レビュー履歴
- `openui_library`: 許可済み10部品の OpenUI ライブラリと応答検証
- `document_ocr_adapter`: PDF 検査・OCR バックエンド同一性確認・正規化
- `reportmeta`: プロバイダー抽象化、候補検証、OCR ページへの根拠接地
- `api_server`: 認証・レート制限・監査・HTTP API（Hono）
- `web_client`: ブラウザのレビュー画面・IndexedDB 保存・API/OpenUI 呼び出し
- `document_ocr_service`: Python FastAPI の OCR サービスと公開 URL 取得制限
- `project_scripts`: gold 評価・フィクスチャ生成・実サービス確認スクリプト

主な禁止依存はブラウザから Node サーバー・ReportMeta・Node 組み込みモジュールへの import、共有スキーマからサーバー・UI・OCR への依存、サーバーから Python OCR 実装への直接依存です。

### 既知の限界

AEL 0.2.0 は TypeScript の相対 import をソースファイルに解決し、禁止依存を `arch/forbidden-dep` として報告します。`exports` が `dist` を指すワークスペースパッケージを名前で import した場合、AEL は参照先をソースファイルに結び付けられません。ブラウザ側の変更をレビューするときは、`@policygos/reportmeta` などサーバー向けパッケージの import も確認してください。`exports` にソースを指す条件を追加した場合は、AEL が検出できる範囲を再確認してください。
