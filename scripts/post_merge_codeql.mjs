// Runs CodeQL for one merged commit as a workflow run of its own and waits for it.
// Inside the validation run, an unrelated failing job marked the CodeQL
// configurations as failed on the code scanning status page.
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ensure = (condition, message) => { if (!condition) throw new Error(message); };
const POLL_MS = 30_000;
const DEADLINE_MS = 80 * 60_000;
// A download can break inside one analysis (the Android NDK archive, 2026-12-17). No
// other workflow reruns CodeQL, so this one reruns its failed jobs up to the last attempt.
const MAX_ATTEMPTS = 3;
// The API may still show the failed attempt for a while after a rerun request.
const RETRY_GRACE_MS = 5 * 60_000;

export const runTitle = sha => `CodeQL ${sha}`;

export async function requireCodeql({ repo, sha, gh, sleep, now }) {
  ensure(/^[\w.-]+\/[\w.-]+$/.test(repo ?? '') && /^[a-f0-9]{40}$/.test(sha ?? ''), 'Invalid source identity');
  const list = () => {
    const { workflow_runs: runs } = JSON.parse(gh(['api',
      `repos/${repo}/actions/workflows/codeql.yml/runs?branch=master&event=workflow_dispatch&per_page=50`]));
    ensure(Array.isArray(runs), 'Missing CodeQL runs');
    return runs.filter(run => run.display_title === runTitle(sha) && run.head_branch === 'master')
      .sort((a, b) => b.id - a.id);
  };
  const passed = run => run.status === 'completed' && run.conclusion === 'success';
  const before = list();
  let id = (before.find(passed) ?? before.find(run => run.status !== 'completed'))?.id;
  if (!id) gh(['workflow', 'run', 'codeql.yml', '--repo', repo, '--ref', 'master', '-f', `source_sha=${sha}`]);
  const known = new Set(before.map(run => run.id));
  const deadline = now() + DEADLINE_MS;
  let failedAt = null;
  let rerunOf = null;
  while (now() < deadline) {
    let runs = [];
    try { runs = list(); } catch (error) { console.error(`CodeQL status unavailable, asking again: ${error.message}`); }
    id ??= runs.find(run => !known.has(run.id))?.id;
    const run = runs.find(candidate => candidate.id === id);
    if (run && passed(run)) return run.id;
    if (run?.status === 'completed') {
      const attempt = run.run_attempt ?? 1;
      ensure(attempt < MAX_ATTEMPTS, `CodeQL run ${run.id} ended as ${run.conclusion} after ${attempt} attempts`);
      if (rerunOf !== `${run.id}/${attempt}`) {
        gh(['run', 'rerun', String(run.id), '--failed', '--repo', repo]);
        rerunOf = `${run.id}/${attempt}`;
        failedAt = now();
      }
      ensure(now() - failedAt < RETRY_GRACE_MS, `CodeQL run ${run.id} ended as ${run.conclusion}`);
    } else if (run) failedAt = null;
    await sleep(POLL_MS);
  }
  throw new Error('CodeQL did not finish in time');
}

function invokeGh(args) {
  const result = spawnSync('gh', args, { encoding: 'utf8', timeout: 30_000, maxBuffer: 8 * 1024 * 1024 });
  ensure(!result.error && !result.signal && result.status === 0, `gh ${args[0]} failed: ${result.stderr ?? ''}`);
  return result.stdout;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const id = await requireCodeql({ repo: process.env.GITHUB_REPOSITORY, sha: process.env.GITHUB_SHA, gh: invokeGh,
      sleep: ms => new Promise(done => { setTimeout(done, ms); }), now: Date.now });
    console.log(`CodeQL run ${id} passed for ${process.env.GITHUB_SHA}`);
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
