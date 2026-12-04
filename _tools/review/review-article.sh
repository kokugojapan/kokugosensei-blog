#!/bin/bash
# 対話で書いた・直した記事の内容検品（Mac用）。PASS した記事だけを台帳 _tools/review/ledger.tsv に記録する。
# 台帳に無い版の記事は npm test と GitHub Actions の check で落ち、デプロイされない。
#
#   bash _tools/review/review-article.sh [--engine codex|opus|sonnet] [--force] <記事.md> [<記事.md> ...]
#
# --engine は記事を書いた担当と別のものを選ぶ（同じモデルの自己検品で合格にしない）。
#   codex  … Codex Terra（既定。対話で Claude が書いた・直した記事）
#   opus   … Claude Opus（Sonnet や Codex が書いた記事）
#   sonnet … Claude Sonnet（Opus が書き，Codex が使えないとき）
# 結果: 全件PASSで exit 0。FAIL・形式不正が1件でもあれば exit 1（ISSUE行を表示。記事を直して再実行する）。
set -uo pipefail
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

ENGINE=codex
FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --engine) [ $# -ge 2 ] || exit 2; ENGINE="$2"; shift 2 ;;
    --force) FORCE=1; shift ;;
    --) shift; break ;;
    -*) echo "不明なオプション: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done
case "$ENGINE" in codex|opus|sonnet) ;; *) echo "engine は codex|opus|sonnet" >&2; exit 2 ;; esac
CODEX_REVIEW_RUNNER="${CODEX_REVIEW_RUNNER:-$HOME/.local/bin/codex-run.sh}"
[ $# -ge 1 ] || { sed -n 2,11p "$0"; exit 2; }

REPO=$(cd "$(dirname "$0")/../.." && pwd)
TMPL="$REPO/_tools/review/review.tmpl.md"
umask 077
OUTDIR=$(mktemp -d "${TMPDIR:-/tmp}/kokugo-blog-review.XXXXXXXX") || exit 2
snapshot="$OUTDIR/article.md"
trap 'rm -f -- "$snapshot"' EXIT
cd "$REPO" || exit 2

rc_all=0
for f in "$@"; do
  f="${f#./}"; f="${f#$REPO/}"
  [ -f "$f" ] || { echo "NG  ${f}（ファイルが無い）"; rc_all=1; continue; }
  slug=$(basename "$f" .md)
  out=$(mktemp "$OUTDIR/$slug.review.XXXXXXXX") || { rc_all=1; continue; }
  if ! cp -- "$f" "$snapshot" || ! shasum_line=$(shasum -a 256 -- "$snapshot"); then
    echo "NG  ${f}（検品用のコピーを用意できない）"; rc_all=1; continue
  fi
  reviewed_sha=${shasum_line%% *}
  if [ "$FORCE" -eq 0 ]; then
    node scripts/review-ledger.mjs known "$f" "$reviewed_sha" >/dev/null
    known_rc=$?
    if [ "$known_rc" -eq 0 ]; then
      if ! current_line=$(shasum -a 256 -- "$f") || [ "${current_line%% *}" != "$reviewed_sha" ]; then
        echo "NG  ${f}（検品記録の確認中に本文が変わったためSKIPしない）"; rc_all=1; continue
      fi
      echo "SKIP ${f}（同じ版が検品済み。再検品は --force）"
      continue
    elif [ "$known_rc" -ne 1 ]; then
      echo "NG  ${f}（台帳を確認できないため残りの検品も停止）"; rc_all=1; break
    fi
  fi
  # レビュー中に原本が保存されても、判定には独立したコピーの本文を使う。
  # sed の置換文字をエスケープし、既存資料確認の作業場所は変えない。
  snapshot_for_sed=$(printf '%s' "$snapshot" | sed 's/[\\&|]/\\&/g')
  prompt=$(sed -e "s|__FILE__|$snapshot_for_sed|g" -e 's/作業ディレクトリからの相対パス/検品専用のコピー/g' "$TMPL") || { rc_all=1; continue; }
  case "$ENGINE" in
    codex)
      reviewer="codex-terra"
      "$CODEX_REVIEW_RUNNER" -C "$REPO" -m read -o "$out" --model gpt-5.6-terra -- "$prompt" >/dev/null 2>&1 ;;
    opus|sonnet)
      reviewer="claude-$ENGINE"
      claude -p "$prompt" --model "$ENGINE" --effort high --permission-mode dontAsk \
        --tools "Read,Glob,Grep" --allowedTools "Read,Glob,Grep" \
        --strict-mcp-config --mcp-config '{"mcpServers":{}}' --no-session-persistence \
        --output-format text > "$out" 2>/dev/null ;;
    *) echo "engine は codex|opus|sonnet"; exit 2 ;;
  esac
  review_rc=$?
  if [ "$review_rc" -ne 0 ] || [ ! -s "$out" ]; then
    echo "NG  ${f}（校閲未完了または出力が空。残りの検品を停止。rc=${review_rc}、出力: ${out}）"; rc_all=1; break
  fi
  if ! shasum_after=$(shasum -a 256 -- "$snapshot") || [ "${shasum_after%% *}" != "$reviewed_sha" ]; then
    echo "NG  ${f}（検品中にコピーが変わったため記録しない）"; rc_all=1; continue
  fi
  res=$(node scripts/review-ledger.mjs parse "$out"); prc=$?
  if [ "$prc" -eq 0 ]; then
    if node scripts/review-ledger.mjs record "$f" "$reviewer" "$reviewed_sha" >/dev/null; then
      echo "PASS ${f}（${reviewer}。台帳に記録）"
    else
      echo "NG  ${f}（検品した版を台帳に記録できない）"
      rc_all=1
    fi
  else
    echo "FAIL ${f}（${reviewer}。出力: ${out}）"
    printf '%s\n' "$res" | sed 's/^/     /'
    rc_all=1
    if [ "$prc" -ne 1 ]; then
      echo "NG  検品の出力形式が不正なため残りの検品を停止"
      break
    fi
  fi
done
exit "$rc_all"
