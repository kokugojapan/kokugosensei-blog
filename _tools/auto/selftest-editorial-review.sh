#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../.." && pwd)
review="$repo/_tools/auto/editorial-review.sh"
fixture=$(mktemp -d "${TMPDIR:-/tmp}/kokugo-editorial-selftest.XXXXXX")
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
git init -q
mkdir -p src/content/blog bin
file=src/content/blog/example.md
printf '説明に必要な例題の本文\n' > "$file"

export KOKUGO_BLOG_STATE="$fixture/state"
export CLAUDE_BIN="$fixture/bin/claude"
export MOCK_RESULT=EDITORIAL_PASS_V1
cat > "$CLAUDE_BIN" <<'MOCK'
#!/usr/bin/env bash
set -eu
grep -q '例題の本文'
[ "$MOCK_RESULT" != ERROR ] || exit 75
printf '%s\n' "$MOCK_RESULT"
MOCK
chmod +x "$CLAUDE_BIN"

# Only the explicit article from the automatic publisher can be reviewed.
bash "$review" "$file" | grep -q 'status=pass .*model=claude-opus-5-5'
CLAUDE_MODEL=opus bash "$review" "$file" | grep -q 'status=pass .*model=claude-sonnet-5'

expect_hold() {
  local expected="$1" candidate="${2-$file}" result
  if result=$(bash "$review" "$candidate" 2>&1); then
    printf 'Expected hold (%s); instead got %s\n' "$expected" "$result" >&2
    exit 1
  fi
  [ "$result" = "KOKUGO_BLOG_REVIEW status=hold reason=$expected" ]
}

MOCK_RESULT=EDITORIAL_HOLD_V1:EVIDENCE expect_hold EVIDENCE
MOCK_RESULT='EDITORIAL_PASS_V1 but errors remain' expect_hold invalid_verdict
MOCK_RESULT='' expect_hold invalid_verdict
MOCK_RESULT=ERROR expect_hold reviewer_unavailable
expect_hold invalid_candidate ""
expect_hold invalid_candidate "/etc/passwd"
rm "$file"
ln -s /dev/null "$file"
expect_hold invalid_candidate
printf 'SELFTEST_OK editorial review: pass, hold, malformed, unavailable, invalid path\n'
