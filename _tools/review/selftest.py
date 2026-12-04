#!/usr/bin/env python3
"""Review runner regression checks; fake reviewer, no AI or production writes."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import shlex

ROOT = Path(__file__).resolve().parents[2]


class ReviewTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='blog-review-test-')
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for name in ('_tools/review/review-article.sh', '_tools/review/review.tmpl.md',
                     'scripts/review-ledger.mjs'):
            dest = self.root / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, dest)
        self.ledger = self.root / '_tools/review/ledger.tsv'
        self.ledger.write_text('')
        self.calls = self.root / 'calls'
        self.fake = self.root / 'reviewer'
        self.fake.write_text('''#!/usr/bin/env python3
import os, sys
from pathlib import Path
args = sys.argv[1:]
with open(os.environ['TEST_CALLS'], 'a') as f: f.write('call\\n')
mode = os.environ.get('TEST_MODE', 'pass')
if mode == 'error': sys.exit(3)
out = Path(args[args.index('-o')+1])
if mode == 'empty': out.write_text(''); sys.exit(0)
if mode == 'malformed': out.write_text('unknown'); sys.exit(0)
if mode == 'extra': out.write_text('REVIEW_VERDICT PASS\\nunexpected prose\\n'); sys.exit(0)
if mode == 'bad_issue': out.write_text('ISSUE|missing columns\\nREVIEW_VERDICT FAIL\\n'); sys.exit(0)
if mode == 'bad_category': out.write_text('ISSUE|a|not-a-category|b|c\\nREVIEW_VERDICT FAIL\\n'); sys.exit(0)
if mode == 'fail': out.write_text('ISSUE|a|1 国語知識|b|c\\nREVIEW_VERDICT FAIL\\n'); sys.exit(0)
if mode == 'change':
    with open(os.environ['TEST_ARTICLE'], 'a') as f: f.write('changed')
out.write_text('REVIEW_VERDICT PASS\\n')
''')
        self.fake.chmod(0o755)
        self.env = dict(os.environ, CODEX_REVIEW_RUNNER=str(self.fake),
                        TEST_CALLS=str(self.calls), TMPDIR=str(self.root))
        self.a = self.article('one', 'article one')
        self.b = self.article('two', 'article two')

    def article(self, name, body):
        p = self.root / f'src/content/blog/{name}.md'
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(body)
        return p

    def record(self, p):
        digest = hashlib.sha256(p.read_bytes()).hexdigest()
        with self.ledger.open('a') as f:
            f.write(f'{digest}\t{p.stem}\t2026-12-04\tindependent-reviewer\n')

    def run_review(self, *args, mode='pass'):
        env = dict(self.env, TEST_MODE=mode, TEST_ARTICLE=str(self.a))
        return subprocess.run(['bash', str(self.root / '_tools/review/review-article.sh'),
                               *map(str, args)], env=env, capture_output=True, text=True)

    def count(self):
        return len(self.calls.read_text().splitlines()) if self.calls.exists() else 0

    def test_known_skips_ai_and_keeps_ledger(self):
        self.record(self.a)
        before = self.ledger.read_bytes()
        result = self.run_review(self.a, self.a)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.count(), 0)
        self.assertEqual(self.ledger.read_bytes(), before)
        self.assertEqual(result.stdout.count('SKIP'), 2)

    def test_new_changed_and_force_are_reviewed(self):
        self.assertEqual(self.run_review(self.a).returncode, 0)
        self.a.write_text('changed article')
        self.assertEqual(self.run_review(self.a).returncode, 0)
        self.assertEqual(self.run_review('--force', self.a).returncode, 0)
        self.assertEqual(self.count(), 3)

    def test_matching_content_different_article_not_skipped(self):
        self.record(self.a)
        self.b.write_bytes(self.a.read_bytes())
        self.assertEqual(self.run_review(self.b).returncode, 0)
        self.assertEqual(self.count(), 1)

    def test_upstream_errors_stop_batch_without_pass(self):
        for mode in ('error', 'empty', 'malformed', 'extra', 'bad_issue', 'bad_category'):
            with self.subTest(mode=mode):
                before = self.count()
                result = self.run_review(self.a, self.b, mode=mode)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(self.count() - before, 1)
                self.assertEqual(self.ledger.read_text(), '')

    def test_content_fail_continues_without_pass(self):
        self.assertNotEqual(self.run_review(self.a, self.b, mode='fail').returncode, 0)
        self.assertEqual(self.count(), 2)
        self.assertEqual(self.ledger.read_text(), '')

    def test_mutation_during_review_is_not_recorded(self):
        self.assertNotEqual(self.run_review(self.a, mode='change').returncode, 0)
        self.assertEqual(self.ledger.read_text(), '')

    def test_unreadable_ledger_stops_before_ai(self):
        self.ledger.unlink()
        self.ledger.mkdir()
        self.assertNotEqual(self.run_review(self.a, self.b).returncode, 0)
        self.assertEqual(self.count(), 0)

    def test_mutation_after_known_is_not_skipped(self):
        self.record(self.a)
        bin_dir = self.root / 'bin'
        bin_dir.mkdir()
        node = bin_dir / 'node'
        real_node = shutil.which('node')
        node.write_text('#!/bin/bash\n' + shlex.quote(real_node) + ' "$@"\nrc=$?\n'
                        'if [ "${2:-}" = known ] && [ "$rc" -eq 0 ]; then\n'
                        '  printf changed >> "$TEST_ARTICLE"\nfi\nexit "$rc"\n')
        node.chmod(0o755)
        self.env['PATH'] = str(bin_dir) + os.pathsep + os.environ['PATH']
        result = self.run_review(self.a)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.count(), 0)
        self.assertFalse(any(line.startswith('SKIP ') for line in result.stdout.splitlines()))

    def test_invalid_engine_rejected_even_when_known(self):
        self.record(self.a)
        self.assertEqual(self.run_review('--engine', 'bad', self.a).returncode, 2)
        self.assertEqual(self.count(), 0)


if __name__ == '__main__':
    unittest.main(verbosity=2)
