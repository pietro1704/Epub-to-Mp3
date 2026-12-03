import test from 'node:test';
import assert from 'node:assert/strict';
import { areasOf, overlaps, priority, plan, testedBase, gather, invokeGh } from './merge_queue.mjs';

const pr = (number, extra = {}) => ({ number, head: `${number}`.padStart(40, '0'), labels: [], files: [], green: true,
  testedBase: 'b'.repeat(40), changedSince: [], gatePending: false, ...extra });

test('paths map to areas; crates and .github touch every area; docs touch none', () => {
  assert.deepEqual([...areasOf(['ios/EpubToMp3/A.swift', 'macos/B.swift'])], ['apple']);
  assert.deepEqual([...areasOf(['flutter_app/lib/a.dart'])], ['flutter']);
  assert.deepEqual([...areasOf(['web/a.js', 'ruby_app/b.rb'])], ['web']);
  assert.deepEqual([...areasOf(['scripts/a.mjs'])], ['ci']);
  for (const path of ['crates/converter-core/src/a.rs', 'Cargo.lock', '.github/workflows/ci.yml'])
    assert.deepEqual([...areasOf([path])].sort(), ['apple', 'ci', 'core', 'flutter', 'web'].sort());
  assert.deepEqual([...areasOf(['docs/a.md', 'README.md'])], []);
});

test('overlap needs a shared area; docs-only overlaps nothing', () => {
  assert.equal(overlaps(['flutter_app/a.dart'], ['ios/a.swift']), false);
  assert.equal(overlaps(['flutter_app/a.dart'], ['flutter_app/b.dart']), true);
  assert.equal(overlaps(['flutter_app/a.dart'], ['crates/x.rs']), true);
  assert.equal(overlaps(['crates/x.rs'], ['ios/a.swift']), true);
  assert.equal(overlaps(['docs/a.md'], ['crates/x.rs']), false);
  assert.equal(overlaps(['flutter_app/a.dart'], ['docs/a.md']), false);
});

test('order is P0, then P1, then oldest number', () => {
  const list = [pr(5), pr(3, { labels: ['P1'] }), pr(9, { labels: ['P0'] }), pr(2), pr(7, { title: '[P0] fix' })];
  assert.deepEqual(list.map(priority), [2, 1, 0, 2, 0]);
  const docs = list.map(p => ({ ...p, files: ['docs/a.md'] }));
  assert.deepEqual(plan({ prs: docs }).merge.map(m => m.pr), [7, 9, 3, 2, 5]);
});

test('a green PR with no overlap since its tested base merges at once', () => {
  const result = plan({ prs: [pr(10, { files: ['flutter_app/a.dart'], changedSince: ['ios/a.swift'] })] });
  assert.deepEqual(result, { merge: [{ pr: 10, head: pr(10).head }], refresh: null });
});

test('overlap refreshes the branch instead of merging; one refresh per pass', () => {
  const result = plan({ prs: [
    pr(10, { files: ['flutter_app/a.dart'], changedSince: ['flutter_app/b.dart'] }),
    pr(11, { files: ['web/a.js'], changedSince: ['web/b.js'] }),
    pr(12, { files: ['ios/a.swift'], changedSince: ['flutter_app/b.dart'] }),
  ] });
  assert.deepEqual(result.merge.map(m => m.pr), [12]);
  assert.deepEqual(result.refresh, { pr: 10, head: pr(10).head });
});

test('a refresh in flight blocks other refreshes but not non-overlapping merges', () => {
  const result = plan({ prs: [
    pr(10, { files: ['flutter_app/a.dart'], changedSince: ['flutter_app/b.dart'] }),
    pr(12, { files: ['ios/a.swift'], changedSince: [] }),
    pr(13, { green: false, gatePending: true, files: ['web/a.js'] }),
  ] });
  assert.deepEqual(result.merge.map(m => m.pr), [12]);
  assert.equal(result.refresh, null);
});

test('an unknown tested base counts as overlap; red PRs are left alone', () => {
  const result = plan({ prs: [pr(10, { files: ['web/a.js'], testedBase: null }), pr(11, { green: false })] });
  assert.deepEqual(result.merge, []);
  assert.deepEqual(result.refresh, { pr: 10, head: pr(10).head });
});

test('the tested base is the base sha the CI run recorded for the PR', () => {
  const run = { head_sha: 'h'.repeat(40), pull_requests: [{ number: 4, base: { sha: 'a'.repeat(40) } }] };
  assert.equal(testedBase(run, 4), 'a'.repeat(40));
  assert.equal(testedBase(run, 5), null);
  assert.equal(testedBase({ pull_requests: [] }, 4), null);
  assert.equal(testedBase({ pull_requests: [{ number: 4, base: { sha: 'zz' } }] }, 4), null);
});

test('gather reads files, run base and the master files since that base', () => {
  const calls = [];
  const invoke = (args) => {
    calls.push(args.join(' '));
    const last = args.at(-1);
    if (args[0] === 'pr' && args[1] === 'list') return JSON.stringify([{ number: 4, isDraft: false, baseRefName: 'master',
      headRefOid: 'h'.repeat(40), labels: [{ name: 'P1' }], title: 't', mergeStateStatus: 'CLEAN',
      statusCheckRollup: [], files: [{ path: 'web/a.js' }] }]);
    if (last.includes('/actions/runs/77')) return JSON.stringify({ pull_requests: [{ number: 4, base: { sha: 'a'.repeat(40) } }] });
    if (last.includes('/compare/' + 'a'.repeat(40) + '...master')) return JSON.stringify({ files: [{ filename: 'web/b.js' }] });
    throw new Error(`unexpected ${last}`);
  };
  const [one] = gather({ repo: 'o/r', invoke, eligible: () => ({ eligible: true, ci_run: 77 }) });
  assert.deepEqual({ ...one }, { number: 4, head: 'h'.repeat(40), labels: ['P1'], title: 't', files: ['web/a.js'], green: true,
    testedBase: 'a'.repeat(40), changedSince: ['web/b.js'], gatePending: false });
});

test('only the update-branch call carries the update token', () => {
  const seen = [];
  const spawn = (_cmd, args, options) => { seen.push({ args, env: options.env }); return { status: 0, stdout: '' }; };
  const env = { GH_TOKEN: 'actions', PR_BRANCH_UPDATE_TOKEN: 'user' };
  invokeGh(['api', '-X', 'PUT', '-f', 'expected_head_sha=abc', 'repos/o/r/pulls/7/update-branch'], { spawn, env });
  invokeGh(['pr', 'list', '--repo', 'o/r'], { spawn, env });
  invokeGh(['api', 'repos/o/r/pulls/7/update-branch'], { spawn, env });
  assert.equal(seen[0].env.GH_TOKEN, 'user');
  assert.equal(seen[1].env.GH_TOKEN, 'actions');
  assert.equal(seen[2].env.GH_TOKEN, 'actions');
  for (const call of seen) assert.equal(call.env.PR_BRANCH_UPDATE_TOKEN, undefined);
});
