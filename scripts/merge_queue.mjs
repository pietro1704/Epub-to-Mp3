#!/usr/bin/env node
// Merge queue on top of the guarded merge, because GitHub's native queue is not
// available here. A green PR merges at once unless master moved, since the base its
// CI tested, in an area the PR also touches; then its branch is refreshed so CI
// reruns on the new base. One refresh at a time. Reads metadata only.
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { guardedMerge } from './guarded_pr_merge.mjs';

const SHA = /^[0-9a-f]{40}$/;
const AREAS = ['apple', 'core', 'flutter', 'web', 'ci'];
const EVERY = ['crates/', '.github/'];

function areaOf(path) {
  if (EVERY.some(prefix => path.startsWith(prefix)) || path === 'Cargo.toml' || path === 'Cargo.lock') return AREAS;
  if (path.startsWith('ios/') || path.startsWith('macos/')) return ['apple'];
  if (path.startsWith('flutter_app/')) return ['flutter'];
  if (path.startsWith('web/') || path.startsWith('ruby_app/')) return ['web'];
  if (path.startsWith('scripts/')) return ['ci'];
  // Docs and anything else unlisted touch no area.
  return [];
}
export const areasOf = (files) => new Set(files.flatMap(areaOf));
export function overlaps(prFiles, masterFiles) {
  const mine = areasOf(prFiles);
  return [...areasOf(masterFiles)].some(area => mine.has(area));
}
export function priority(pr) {
  const marks = [...(pr.labels ?? []), pr.title ?? ''].join(' ').toUpperCase();
  if (/\bP0\b/.test(marks)) return 0;
  if (/\bP1\b/.test(marks)) return 1;
  return 2;
}
/** The master commit the PR's passing CI tested: `pull_requests[].base.sha` of its workflow run. */
export function testedBase(run, number) {
  const entry = (run?.pull_requests ?? []).find(candidate => candidate?.number === number);
  const sha = entry?.base?.sha;
  return typeof sha === 'string' && SHA.test(sha) ? sha : null;
}
/** Pure decision: which green PRs merge now (in order) and the one PR to refresh, if any. */
export function plan({ prs }) {
  const ordered = [...prs].sort((a, b) => priority(a) - priority(b) || a.number - b.number);
  const refreshing = ordered.some(pr => pr.gatePending);
  const merge = [];
  let refresh = null;
  for (const pr of ordered.filter(candidate => candidate.green)) {
    const stale = !pr.testedBase || overlaps(pr.files, pr.changedSince ?? []);
    if (!stale) merge.push({ pr: pr.number, head: pr.head });
    else if (!refresh && !refreshing) refresh = { pr: pr.number, head: pr.head };
  }
  return { merge, refresh };
}

function invokeGh(args) {
  const result = spawnSync('gh', args, { env: process.env, encoding: 'utf8', timeout: 30000, maxBuffer: 16 * 1024 * 1024 });
  if (result.error || result.signal || result.status !== 0) throw new Error('GitHub operation failed');
  return result.stdout;
}
export function gather({ repo, invoke = invokeGh, eligible }) {
  const fields = 'number,title,labels,isDraft,baseRefName,headRefOid,mergeStateStatus,statusCheckRollup,files';
  const list = JSON.parse(invoke(['pr', 'list', '--repo', repo, '--state', 'open', '--base', 'master', '--limit', '200', '--json', fields]));
  return list.filter(pr => pr.isDraft === false).map(pr => {
    const gate = (pr.statusCheckRollup ?? []).filter(check => check?.name === 'PR gate');
    const verdict = eligible ? eligible(pr) : guardedMerge({ repo, pr: String(pr.number), head: pr.headRefOid, invoke });
    let base = null;
    let changedSince = [];
    if (verdict.eligible) {
      base = testedBase(JSON.parse(invoke(['api', `repos/${repo}/actions/runs/${verdict.ci_run}`])), pr.number);
      if (base) changedSince = (JSON.parse(invoke(['api', `repos/${repo}/compare/${base}...master`])).files ?? []).map(file => file.filename);
    }
    return { number: pr.number, head: pr.headRefOid, labels: (pr.labels ?? []).map(label => label.name), title: pr.title,
      files: (pr.files ?? []).map(file => file.path), green: verdict.eligible, testedBase: base, changedSince,
      gatePending: gate.some(check => check.status !== 'COMPLETED') };
  });
}

export function main(argv = process.argv.slice(2)) {
  const { values } = parseArgs({ args: argv, options: { repo: { type: 'string' }, refresh: { type: 'boolean', default: false } }, strict: true });
  const decision = plan({ prs: gather({ repo: values.repo }) });
  if (values.refresh) {
    if (decision.refresh) invokeGh(['api', '-X', 'PUT', '-f', `expected_head_sha=${decision.refresh.head}`,
      `repos/${values.repo}/pulls/${decision.refresh.pr}/update-branch`]);
    console.log(JSON.stringify({ refresh: decision.refresh }));
  } else console.log(JSON.stringify(decision));
}
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
