#!/usr/bin/env node
// 記事の内容検品の台帳。公開する記事は、本文のSHA-256が台帳にあるもの（＝別担当の検品を通った版）だけにする。
//   node scripts/review-ledger.mjs check                 全記事の現在の版が台帳にあるか（CIとnpm testで実行。無ければ exit 1）
//   node scripts/review-ledger.mjs parse <検品出力>       検品の出力を判定（PASS=0 / FAIL=1 / 形式不正=2）。ISSUE行を表示
//   node scripts/review-ledger.mjs record <記事> <検品担当> [検品済みSHA-256] PASSを確認した版だけを台帳に追記
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, appendFileSync, existsSync } from 'node:fs';
import { join, basename, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const LEDGER = join(ROOT, '_tools/review/ledger.tsv');
const BLOG = join(ROOT, 'src/content/blog');

const sha = (p) => createHash('sha256').update(readFileSync(p)).digest('hex');
const today = () => new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Tokyo' }).format(new Date());

function ledgerHashes() {
  if (!existsSync(LEDGER)) return new Set();
  return new Set(
    readFileSync(LEDGER, 'utf8').split('\n')
      .filter((l) => l && !l.startsWith('#'))
      .map((l) => l.split('\t')[0]),
  );
}

const [cmd, a1, a2, expectedSha] = process.argv.slice(2);

if (cmd === 'check') {
  const ok = ledgerHashes();
  const missing = readdirSync(BLOG)
    .filter((f) => /\.mdx?$/.test(f))
    .filter((f) => !ok.has(sha(join(BLOG, f))));
  if (missing.length) {
    console.error(`内容検品を通っていない記事が ${missing.length} 本あります（公開できません）:`);
    for (const f of missing) console.error(`  src/content/blog/${f}`);
    console.error('別担当の検品を通してから台帳に記録してください: bash _tools/review/review-article.sh <記事>');
    process.exit(1);
  }
  console.log(`review-ledger: 全記事が検品済み（${readdirSync(BLOG).filter((f) => /\.mdx?$/.test(f)).length}本）`);
} else if (cmd === 'parse') {
  const lines = readFileSync(a1, 'utf8').split('\n').map((l) => l.trim().replace(/^`|`$/g, ''));
  const issues = lines.filter((l) => l.startsWith('ISSUE|'));
  const verdicts = lines.filter((l) => /^REVIEW_VERDICT (PASS|FAIL)$/.test(l));
  for (const i of issues) console.log(i);
  if (verdicts.length !== 1) { console.log('REVIEW_PARSE 判定行が1行ではない'); process.exit(2); }
  const v = verdicts[0].split(' ')[1];
  if (v === 'PASS' && issues.length === 0) process.exit(0);
  if (v === 'FAIL' && issues.length > 0) process.exit(1);
  console.log(`REVIEW_PARSE 判定(${v})とISSUE件数(${issues.length})が食い違う`);
  process.exit(2);
} else if (cmd === 'record') {
  if (!a1 || !a2 || !existsSync(a1) || (expectedSha !== undefined && !/^[a-f0-9]{64}$/.test(expectedSha))) {
    console.error('usage: record <記事> <検品担当> [検品済みSHA-256]');
    process.exit(2);
  }
  try {
    const currentSha = sha(a1);
    if (expectedSha !== undefined && currentSha !== expectedSha) {
      console.error('検品した版と現在の記事が違うため記録しません。変更後の記事を再検品してください。');
      process.exit(1);
    }
    appendFileSync(LEDGER, `${currentSha}\t${basename(a1).replace(/\.mdx?$/, '')}\t${today()}\t${a2}\n`);
    console.log(`review-ledger: 記録 ${basename(a1)} (${a2})`);
  } catch (err) {
    console.error(`review-ledger: 台帳に記録できません: ${err.message}`);
    process.exit(1);
  }
} else {
  console.error('usage: check | parse <出力> | record <記事> <検品担当> [検品済みSHA-256]');
  process.exit(2);
}
