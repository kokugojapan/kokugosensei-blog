#!/bin/bash
# 対話で書いた・直した記事の内容検品（Mac用）。PASS した記事だけを台帳 _tools/review/ledger.tsv に記録する。
# 台帳に無い版の記事は npm test と GitHub Actions の check で落ち、デプロイされない。
#
#   bash _tools/review/review-article.sh [--engine codex|opus|sonnet] <記事.md> [<記事.md> ...]
#
# --engine は記事を書いた担当と別のものを選ぶ（同じモデルの自己検品で合格にしない）。
#   codex  … Codex Terra（既定。対話で Claude が書いた・直した記事）
#   opus   … Claude Opus（Sonnet や Codex が書いた記事）
#   sonnet … Claude Sonnet（Opus が書き，Codex が使えないとき）
# 結果: 全件PASSで exit 0。FAIL・形式不正が1件でもあれば exit 1（ISSUE行を表示。記事を直して再実行する）。
set -uo pipefail
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

ENGINE=codex
if [ "${1:-}" = "--engine" ]; then ENGINE="${2:-}"; shift 2; fi
[ $# -ge 1 ] || { sed -n 2,11p "$0"; exit 2; }

REPO=$(cd "$(dirname "$0")/../.." && pwd)
TMPL="$REPO/_tools/review/review.tmpl.md"
OUTDIR="${TMPDIR:-/tmp}/kokugo-blog-review"
mkdir -p "$OUTDIR"
cd "$REPO" || exit 2

rc_all=0
for f in "$@"; do
  f="${f#./}"; f="${f#$REPO/}"
  [ -f "$f" ] || { echo "NG  ${f}（ファイルが無い）"; rc_all=1; continue; }
  slug=$(basename "$f" .md)
  out="$OUTDIR/$slug.$(date +%s).txt"
  prompt=$(sed -e "s|__FILE__|$f|g" "$TMPL")
  case "$ENGINE" in
    codex)
      reviewer="codex-terra"
      "$HOME/.local/bin/codex-run.sh" -C "$REPO" -m read -o "$out" --model gpt-5.6-terra -- "$prompt" >/dev/null 2>&1 ;;
    opus|sonnet)
      reviewer="claude-$ENGINE"
      claude -p "$prompt" --model "$ENGINE" --effort high --permission-mode dontAsk \
        --tools "Read,Glob,Grep" --allowedTools "Read,Glob,Grep" \
        --strict-mcp-config --mcp-config '{"mcpServers":{}}' --no-session-persistence \
        --output-format text > "$out" 2>/dev/null ;;
    *) echo "engine は codex|opus|sonnet"; exit 2 ;;
  esac
  if [ ! -s "$out" ]; then echo "NG  ${f}（検品の出力が空。$ENGINE を起動できたか確認）"; rc_all=1; continue; fi
  res=$(node scripts/review-ledger.mjs parse "$out"); prc=$?
  if [ "$prc" -eq 0 ]; then
    node scripts/review-ledger.mjs record "$f" "$reviewer" >/dev/null
    echo "PASS ${f}（${reviewer}。台帳に記録）"
  else
    echo "FAIL ${f}（${reviewer}。出力: ${out}）"
    printf '%s\n' "$res" | sed 's/^/     /'
    rc_all=1
  fi
done
exit "$rc_all"
