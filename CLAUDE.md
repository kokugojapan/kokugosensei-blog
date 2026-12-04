# CLAUDE.md — kokugosensei-blog

中学受験国語ブログ（blog.kokugosensei.com）。Astro + GitHub Pages。
このリポジトリは Public。コミット内容はすべて全世界に公開されます。

## 絶対にコミットしてはいけないもの

| カテゴリ | 例 | 理由 |
|---|---|---|
| 生徒の個人情報 | 本名・通学塾・住所・電話・成績 | 個人情報保護 |
| 指導記録・議事録の引用 | AI議事録・Notion指導報告書の本文 | クライアント機密 |
| メール本文 | 保護者からのメール・Gmail本文 | 通信の秘密 |
| 内部運営情報 | bridgeStar/ThreeStars 報酬体系・先生名簿 | 取引先機密 |
| API キー・トークン | sk-... / ghp_... / AIza... | セキュリティ |
| 個人用の連絡先 | contact@kokugosensei.com 以外のメール、電話番号 | 個人情報 |

pre-commit フックが上記の多くを自動検知してブロックします。`--no-verify` でのバイパスは内容を確認してから。

## オーナー名

- 本名「水上翔平」と本名のフルネームは記事に出さない
- 「水上先生」も公開面（記事・署名・構造化データ）に出さない（2026-12-03 Shohei指示）．執筆者表示は「国語先生.COM 講師」，自称は「私」
- これ以外の名前を絶対に創作しない（memory: feedback_owner-name-strict 準拠）

## 書いてよいこと

- 中学受験国語の解法・教材レビュー・入試傾向
- 解き方（即答法／増し法／マクロ→ミクロ／ゴール設定→肉付け）の解説。「水上先生」「メソッド」の名で呼ばない
- アフィリエイトリンク（A8/もしも/Amazon等、自社サービス bridgeStar/ThreeStars 含む）
- 一般的な保護者向け情報（ただし特定の生徒・家庭が想起される書き方はNG）

## 文体

- 公開ブログなので保護者向け敬体（です・ます）でOK
- 「お子さん」「保護者」「ご家庭」は記事内では使ってよい（memory の feedback_no-parent-customer-tone は指導報告書向けルールであり、公開ブログはむしろ自然）
- 国語の解法系記事は本人の語彙（即答法／増し法／マクロ→ミクロ等）で書く（memory: feedback_kokugo-output-style）

## 下書きワークフロー

- 下書きは `_drafts/` ディレクトリ（gitignore 対象）に置く
- 公開準備が整ったら `src/content/blog/` に移動 → コミット → push → GitHub Actions が自動デプロイ

## 内容検品（必須・2026-12-03）

自動記事64本に国語知識・例題の正答・字数・事実の誤りがあり、表記の機械検査だけでは公開まで素通りした。再発させないため、公開する記事はすべて別担当の内容検品を通す。

- 台帳 `_tools/review/ledger.tsv` に、検品を通った版の本文SHA-256を記録する。台帳と一致しない記事があると `npm test` と GitHub Actions（`scripts/review-ledger.mjs check`）が落ち、デプロイされない。誤字1字の修正でも検品し直す。
- 自動記事：`_tools/auto/run.sh` が Sonnet で生成 → 機械ガード → Opus で内容検品 → 指摘があれば Sonnet が1回だけ直す → 機械ガードと検品をやり直す → 通れば台帳に記録して公開。通らなければ `_drafts/needs-fix/` に指摘（`<slug>.review.txt`）と一緒に隔離する。
- 対話で記事を書いた・直したとき：push の前に `bash _tools/review/review-article.sh [--engine codex|opus|sonnet] <記事.md>` を実行する。書いた担当と別のものを選ぶ（Claude が書いたら既定の codex）。FAIL の指摘は原文と照らして司令塔が採否を決め、直したら再実行する。PASS した版だけが台帳に入る。
- 指摘を原文と照らし、残った指摘がすべて誤り（検品担当の読み違い・辞書や指針と食い違う）と裁定したときだけ、`node scripts/review-ledger.mjs record <記事> "<検品担当>指摘N件を司令塔裁定で不採用(<根拠>)"` で記録する。根拠を書けない指摘は不採用にしない。
- 手動検品は、同じ記事・本文SHA-256の検品記録があればAIを起動せずSKIPする。本文が変われば再検品する。検品観点を改めて確かめたいときは `--force` を使う。AI起動失敗・空出力・形式不正ではバッチの残件を停止し、解消後に再実行する。
- 台帳を手で書き換えて検品を省かない。検品の観点は `_tools/review/review.tmpl.md` が正本。

## デプロイ

- main ブランチへの push で `.github/workflows/deploy.yml` が起動
- ビルド → GitHub Pages へ自動公開
- 反映は通常 1〜2 分

## カラースキーム

memory: feedback_subject-color-scheme 準拠
- 国語：赤
- 算数：青
- 理科：オレンジ
- 社会：緑

## 関連メモリ

- [[reference_kokugo-method-notion]] — 水上先生メソッドの正典
- [[reference_kokugo-kaiho-framework]] — 解法フレーム
- [[reference_kansai-chugaku-japanese]] — 関西中学受験国語の傾向
- [[reference_kokugosensei-domain-dns]] — DNS 管理（Xserver）
- [[feedback_owner-name-strict]] — オーナー名のルール
- [[feedback_no-icons]] — 絵文字使わない

<!-- code-review-graph MCP tools -->
## MCP Tools: code-review-graph

**This project has a knowledge graph. Start with the code-review-graph
MCP tools to narrow scope, then read the source.** The graph is cheaper than scanning files and
gives you structural context (callers, dependents, test coverage) that file search cannot.

### When to use graph tools FIRST

- **Exploring code**: `semantic_search_nodes_tool` or `query_graph_tool` instead of Grep
- **Understanding impact**: `get_impact_radius_tool` instead of manually tracing imports
- **Code review**: `detect_changes_tool` + `get_review_context_tool` instead of reading entire files
- **Finding relationships**: `query_graph_tool` with callers_of/callees_of/imports_of/tests_for
- **Architecture questions**: `get_architecture_overview_tool` + `list_communities_tool`

### Verify in the source

- Narrow scope with the graph, then read the source. Do not change code from graph output alone.
- For any non-trivial change, read the implementation and the relevant tests before concluding.
- Verify the exact source when touching behavior, database logic, migrations, retries, fallbacks,
  recovery, or compatibility code.
- When the graph and the source disagree, the source wins. The graph may be stale or may not
  model that relationship.
- An empty graph result can mean "not indexed" or "not statically visible", not "does not exist".

### Key Tools

| Tool | Use when |
| ------ | ---------- |
| `detect_changes_tool` | Reviewing code changes — gives risk-scored analysis |
| `get_review_context_tool` | Need source snippets for review — token-efficient |
| `get_impact_radius_tool` | Understanding blast radius of a change |
| `get_affected_flows_tool` | Finding which execution paths are impacted |
| `query_graph_tool` | Tracing callers, callees, imports, tests, dependencies |
| `semantic_search_nodes_tool` | Finding functions/classes by name or keyword |
| `get_architecture_overview_tool` | Understanding high-level codebase structure |
| `refactor_tool` | Planning renames, finding dead code |

### Workflow

1. The graph auto-updates on file changes (via hooks).
2. Use `detect_changes_tool` for code review.
3. Use `get_affected_flows_tool` to understand impact.
4. Use `query_graph_tool` pattern="tests_for" to check coverage.
<!-- /code-review-graph MCP tools -->
