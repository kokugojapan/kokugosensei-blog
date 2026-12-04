#!/bin/bash
set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/../.." && pwd)
RUNNER="$REPO_DIR/_tools/auto/run.sh"
QUARANTINE="$REPO_DIR/_tools/auto/quarantine-generated-untracked.sh"
PROMPT="$REPO_DIR/_tools/auto/prompt.tmpl.md"
BACKLOG="$REPO_DIR/CONTENT-BACKLOG.md"

bash -n "$RUNNER"
python3 "$REPO_DIR/_tools/review/selftest.py"
# AUTOバックログ残数（META・残り7本以下の通知）と当日公開済みガードを、偽repoで run.sh を流して確かめる。
bash "$REPO_DIR/_tools/auto/selftest-backlog-guard.sh"
grep -q -- '--model "$CLAUDE_MODEL"' "$RUNNER"
grep -q -- '--permission-mode dontAsk' "$RUNNER"
grep -q -- '--tools "Read,Write,Edit,Glob,Grep"' "$RUNNER"
grep -q -- '"enabled":true' "$RUNNER"
grep -q -- '"failIfUnavailable":true' "$RUNNER"
grep -q -- '"allowUnsandboxedCommands":false' "$RUNNER"
grep -q -- '--strict-mcp-config' "$RUNNER"
grep -q -- "grep -Eq 'この記事では|本記事では'" "$RUNNER"
grep -q 'stdout (last 200 lines)' "$RUNNER"
grep -q 'rm -f "$CLAUDE_ERR_TMP"' "$RUNNER"
grep -q 'quarantine_generated_untracked "claude_nonzero"' "$RUNNER"
grep -q 'quarantine_generated_untracked "missing_expected_output"' "$RUNNER"
grep -q 'quarantine_generated_untracked "unexpected_write_set"' "$RUNNER"
[ "$(grep -c 'if \[ ! -f "\$FILE" \] || \[ -L "\$FILE" \]; then' "$RUNNER")" -eq 1 ]
[ "$(grep -c 'quarantine_generated_untracked "' "$RUNNER")" -eq 4 ]
# 内容検品: 生成と別モデル・読むだけ・不通過や形式不正は公開しない・通過した版だけを台帳に記録する。
grep -q 'REVIEW_MODEL="${REVIEW_MODEL:-opus}"' "$RUNNER"
grep -q 'review_article 1; RV=$?' "$RUNNER"
grep -q 'quarantine_article needs-fix "内容検品不通過' "$RUNNER"
grep -q 'git add "$FILE" _tools/review/ledger.tsv' "$RUNNER"
LP=$(mktemp "${TMPDIR:-/tmp}/kokugo-review-parse.XXXXXX")
printf 'REVIEW_VERDICT PASS\n' > "$LP"; node "$REPO_DIR/scripts/review-ledger.mjs" parse "$LP" >/dev/null
printf 'ISSUE|a|1 国語知識|b|c\nREVIEW_VERDICT FAIL\n' > "$LP"; set +e; node "$REPO_DIR/scripts/review-ledger.mjs" parse "$LP" >/dev/null; r1=$?
printf 'ISSUE|a|1 国語知識|b|c\nREVIEW_VERDICT PASS\n' > "$LP"; node "$REPO_DIR/scripts/review-ledger.mjs" parse "$LP" >/dev/null; r2=$?
printf '問題ありません\n' > "$LP"; node "$REPO_DIR/scripts/review-ledger.mjs" parse "$LP" >/dev/null; r3=$?; set -e
rm -f "$LP"
[ "$r1" -eq 1 ] && [ "$r2" -eq 2 ] && [ "$r3" -eq 2 ] || { echo "SELFTEST_FAIL review parse r1=$r1 r2=$r2 r3=$r3" >&2; exit 1; }
grep -q 'ロードマップ文は使わず' "$PROMPT"
if grep -Eq 'bypassPermissions|dangerously-bypass-approvals-and-sandbox' "$RUNNER"; then
  echo "SELFTEST_FAIL unsafe bypass flag found" >&2
  exit 1
fi
if grep -Eq 'codex exec|CODEX_MODEL|CODEX_BIN' "$RUNNER"; then
  echo "SELFTEST_FAIL article generation must use Claude, not Codex" >&2
  exit 1
fi
grep -q 'src/content/blog/__SLUG__.md' "$PROMPT"
if grep -q '/Users/shohei/' "$PROMPT"; then
  echo "SELFTEST_FAIL Mac-only path found in prompt" >&2
  exit 1
fi

DUPLICATE_SLUGS=$(awk -F'|' '/^\| *[0-9]+ *\|/ {s=$6; gsub(/[`[:space:]]/,"",s); if (s != "") print s}' "$BACKLOG" | sort | uniq -d)
if [ -n "$DUPLICATE_SLUGS" ]; then
  echo "SELFTEST_FAIL duplicate backlog slugs: $DUPLICATE_SLUGS" >&2
  exit 1
fi

AUTO_CANDIDATES=$(awk -F'|' '
  /^\| *[0-9]+ *\|/ {
    slug=$6; gsub(/[`[:space:]]/,"",slug);
    cluster=$8; gsub(/^[[:space:]]+|[[:space:]]+$/,"",cluster);
    if (cluster ~ /設問タイプ別|記述深掘り|親向け|学年別/ && cluster !~ /志望校|塾別|テーマ論|語彙漢字|読書/ && slug != "") print slug;
  }
' "$BACKLOG" | while IFS= read -r slug; do
  if [ ! -f "$REPO_DIR/src/content/blog/$slug.md" ]; then
    printf '%s\n' "$slug"
  fi
done | wc -l | tr -d ' ')

if [ "$AUTO_CANDIDATES" -lt 1 ]; then
  echo "SELFTEST_FAIL no unpublished AUTO candidate" >&2
  exit 1
fi

# 生成前cleanを前提に、復旧対象をブログ配下のuntracked regular fileへ限定する。
FIXTURE=$(mktemp -d "${TMPDIR:-/tmp}/kokugo-blog-auto-selftest.XXXXXX")
STATE=$(mktemp -d "${TMPDIR:-/tmp}/kokugo-blog-auto-state.XXXXXX")
trap 'rm -rf "$FIXTURE" "$STATE"' EXIT
git -C "$FIXTURE" init -q
git -C "$FIXTURE" config user.email selftest@example.invalid
git -C "$FIXTURE" config user.name selftest
mkdir -p "$FIXTURE/src/content/blog"
printf 'tracked\n' > "$FIXTURE/src/content/blog/tracked.md"
git -C "$FIXTURE" add src/content/blog/tracked.md
git -C "$FIXTURE" commit -qm fixture

expected='src/content/blog/target article.md'
typo='src/content/blog/kokugo-moshi-fukushu-jun番.md'

# target と Unicode typo: typoとtargetを復旧領域へそのまま残す。
printf 'target body\n' > "$FIXTURE/$expected"
printf 'target body\n' > "$STATE/target-original"
: > "$FIXTURE/$typo"
: > "$STATE/typo-original"
result=$(bash "$QUARANTINE" "$FIXTURE" "$STATE" unexpected_write_set)
recovery=$(printf '%s\n' "$result" | sed -n 's/.* recovery=//p')
[ ! -e "$FIXTURE/$expected" ] && [ ! -e "$FIXTURE/$typo" ]
[ -f "$recovery/$expected" ] && [ -f "$recovery/$typo" ]
[ ! -s "$recovery/$typo" ]
cmp -s "$STATE/target-original" "$recovery/$expected"
cmp -s "$STATE/typo-original" "$recovery/$typo"

# targetだけの正常生成ではrunnerが退避ヘルパーを呼ばない（上の呼出し数3で検査）。
printf 'target body\n' > "$FIXTURE/$expected"
[ -f "$FIXTURE/$expected" ]
rm "$FIXTURE/$expected"

# tracked edit と範囲外untracked fileは退避せず、後続write-set guardをブロックし続ける。
printf 'edited\n' > "$FIXTURE/src/content/blog/tracked.md"
printf 'outside\n' > "$FIXTURE/outside artifact.txt"
ln -s "$FIXTURE/outside artifact.txt" "$FIXTURE/src/content/blog/generated link.md"
printf 'target body\n' > "$FIXTURE/$expected"
result=$(bash "$QUARANTINE" "$FIXTURE" "$STATE" tracked_and_outside)
[ -f "$FIXTURE/src/content/blog/tracked.md" ] && [ -f "$FIXTURE/outside artifact.txt" ]
[ -L "$FIXTURE/src/content/blog/generated link.md" ]
[ ! -e "$FIXTURE/$expected" ]
git -C "$FIXTURE" status --porcelain | grep -qx ' M src/content/blog/tracked.md'

# 想定出力がsymlinkならrunnerの出力検査で停止し、退避処理もそのlinkを動かさない。
ln -s "$FIXTURE/outside artifact.txt" "$FIXTURE/$expected"
result=$(bash "$QUARANTINE" "$FIXTURE" "$STATE" invalid_expected_symlink)
printf '%s\n' "$result" | grep -qx 'KOKUGO_BLOG_QUARANTINE status=none reason=invalid_expected_symlink'
[ -L "$FIXTURE/$expected" ]
rm "$FIXTURE/$expected"

# 想定targetがない失敗でも、誤った生成名を残さない。空白を含むパスもそのまま復元可能にする。
missing_expected='src/content/blog/missing target.md'
spaced_typo='src/content/blog/typo file.md'
printf 'typo\n' > "$FIXTURE/$spaced_typo"
printf 'typo\n' > "$STATE/spaced-original"
result=$(bash "$QUARANTINE" "$FIXTURE" "$STATE" missing_expected_output)
recovery=$(printf '%s\n' "$result" | sed -n 's/.* recovery=//p')
[ ! -e "$FIXTURE/$spaced_typo" ] && [ -f "$recovery/$spaced_typo" ]
cmp -s "$STATE/spaced-original" "$recovery/$spaced_typo"

# 自動補充の機械検査: 既存記事の言い換えと対象外クラスタを捨て、新しいテーマは通す（追記はしない）。
grep -q 'maybe_replenish "$REMAINING"' "$RUNNER"
grep -q -- '--tools "Read,Glob,Grep"' "$RUNNER"
CAND="$STATE/replenish-cand.txt"
cat > "$CAND" <<'EOF'
| 中学受験国語の記述で字数が合わないときの削り方と増やし方 | `selftest-dup-jisuu` | 中学受験 国語 記述 字数 | 記述深掘り | 字数が足りない答案と多すぎる答案を並べ、核になる要素を先に決めてから肉付けの順に直す。換言で短くする方法も扱う。検査用の行なので公開しない。 |
| 開成中の国語で長い記述を書き切るための練習の順番 | `selftest-school` | 中学受験 国語 開成 | 志望校別 | 志望校別は自動公開の対象外なので、この行は捨てられなければならない。検査用の行なので公開しない。ここは字数を満たすための文です。 |
| 検査用の新しいテーマで、ほかのどの記事とも重ならない題名 | `selftest-new-topic` | 中学受験 国語 検査 | 設問タイプ別（検査） | 機械検査が新しいテーマを通すことを確かめるための行。CONTENT-BACKLOG.md には追記しない。ここは字数を満たすための文で、六十字を超えるようにしている。 |
EOF
VRES=$(python3 "$REPO_DIR/_tools/auto/replenish_validate.py" "$REPO_DIR" "$CAND" 2000-01-01 --dry-run)
[ "$(printf '%s\n' "$VRES" | head -1)" = "ADDED=1 REJECTED=2" ] || { echo "SELFTEST_FAIL replenish_validate: $VRES" >&2; exit 1; }

echo "SELFTEST_OK auto_candidates=$AUTO_CANDIDATES"
