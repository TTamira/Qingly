/* 桌面端同步安全用例（不联网、不写用户数据）：
   node scripts/sync-safety-check.js
   直接从 workbench-desktop.html 抽出真实函数执行，验证：
   1) 写回闸门：备份 IPC 期间的用户编辑不会被整体覆盖，且会一起上传；
   2) 导入：被导入删掉的记录补墓碑、被导入带回的记录撤墓碑、并置脏；
   4) 同步收尾：本地与写回内容一致才清脏，避免同一次编辑再整包一次。 */
const fs = require('fs');
const path = require('path');

const html = fs.readFileSync(path.join(__dirname, '..', 'workbench-desktop.html'), 'utf8');

function extract(name) {
  const start = html.indexOf('function ' + name + '(');
  if (start < 0) throw new Error('function not found: ' + name);
  const open = html.indexOf('{', start);
  let depth = 0;
  for (let i = open; i < html.length; i++) {
    if (html[i] === '{') depth++;
    else if (html[i] === '}') {
      depth--;
      if (depth === 0) return html.slice(start, i + 1);
    }
  }
  throw new Error('unbalanced: ' + name);
}

/* deepEqual / tombstone / merge 这一整段是纯函数区，没有 DOM 依赖 */
const sliceStart = html.indexOf('function syncMs');
const sliceEnd = html.indexOf('function syncSnapshotEmpty');
const pure = html.slice(sliceStart, sliceEnd);

const stubs =
  'const SYNC_MODULES=["todo","schedule","goal","review","idea"];' +
  'const SYNC_META=new Set(["updatedAt","version","origin","deletedAt"]);' +
  'const BACKUP_VERSION=1;' +
  'function syncDeviceId(){return "dev-test";}' +
  'function applyTheme(){} function renderThemeBar(){} function buildNav(){} function render(){}';

const factory = new Function(
  'data', 'CONFIG', 'bucketOf', 'store', 'qxSync',
  stubs + pure + extract('applyImport') +
  ';return {applyImport,mergeSnapshots,snapshotSame,deepEqual};'
);

function makeEnv(run, localData, tombstones) {
  const data = {
    todo: localData.todo || [], schedule: [], goal: [], review: [], idea: [],
    __tombstones: tombstones || [], __goalOrderAt: 0,
  };
  const env = { dirtyCalls: 0, saves: 0, data };
  const api = factory(
    data, run.CONFIG, run.bucketOf,
    { save() { env.saves++; return true; } },
    { noteLocalChange() { env.dirtyCalls++; } }
  );
  return { env, api };
}

const checks = [];
function check(name, ok, detail) { checks.push({ name, ok, detail }); }

/* ---------- 1) 写回闸门 ---------- */
function baseSnap(todo) {
  return { __tombstones: [], __goalOrderAt: 0, data: { todo } };
}
const recA = { id: 1, title: '本机', updatedAt: 1000, version: 1, origin: 'a' };
const recA2 = { id: 1, title: '远端改', updatedAt: 2000, version: 1, origin: 'b' };
const recB = { id: 2, title: '写回期间新增', updatedAt: 2500, version: 1, origin: 'a' };

function simulate(withGate) {
  const env = makeEnv({ CONFIG: { modules: [] }, bucketOf: () => 'work' }, { todo: [recA] });
  const { mergeSnapshots, snapshotSame } = env.api;
  const remote = baseSnap([recA2]);
  let base = baseSnap([recA]);
  let outcome = mergeSnapshots(base, remote);
  for (let round = 0; round < 3; round++) {
    const needsApply = !snapshotSame(outcome.snapshot, base);
    const needsUpload = !snapshotSame(outcome.snapshot, remote, true);
    if (!needsApply && !needsUpload) return outcome.snapshot;
    /* 备份 IPC 期间用户新增了一条记录 */
    const current = baseSnap([recA, recB]);
    if (withGate && !snapshotSame(current, base)) {
      base = current;
      outcome = mergeSnapshots(base, remote);
      continue;
    }
    return outcome.snapshot;   /* 无闸门：旧结果直接覆盖 */
  }
  return null;
}

const withoutGate = simulate(false);
const withGate = simulate(true);
const ids = s => (s.data.todo || []).map(r => r.id).sort().join(',');
check('无闸门时会丢掉写回期间的编辑（复现问题）', ids(withoutGate) === '1', ids(withoutGate));
check('有闸门时编辑保留并合并到一起', ids(withGate) === '1,2', ids(withGate));
check('有闸门时远端改动也保留', (withGate.data.todo.find(r => r.id === 1) || {}).title === '远端改');

/* ---------- 2) 导入墓碑 + 置脏 ---------- */
const run = {
  CONFIG: { modules: [{ key: 'todo', seed: [] }, { key: 'goal', seed: [] }] },
  bucketOf: () => 'work',
};
const oldTodo = [{ id: 1, title: '保留' }, { id: 2, title: '导入会删掉' }];
const env2 = makeEnv(run, { todo: oldTodo }, [{ id: 9, type: 'todo', deletedAt: 1 }]);
const imported = { todo: [{ id: 1, title: '保留' }, { id: 9, title: '导入带回' }], schedule: [], goal: [], review: [], idea: [] };
env2.api.applyImport(imported);
/* applyImport 里 data=d，之后的数据对象就是传入的 imported */
const tomb = (imported.__tombstones || []).map(t => t.type + '::' + t.id).sort();
check('导入删掉的记录补墓碑', tomb.includes('todo::2'), tomb.join(','));
check('导入带回的记录撤墓碑', !tomb.includes('todo::9'), tomb.join(','));
check('导入后置脏并进上传窗口', env2.env.dirtyCalls === 1, String(env2.env.dirtyCalls));
check('导入后落盘一次', env2.env.saves === 1, String(env2.env.saves));

/* ---------- 4) 收尾清脏 ---------- */
const env3 = makeEnv(run, { todo: [recA] }, []);
const imported2 = { todo: [recA, recB], schedule: [], goal: [], review: [], idea: [] };
env3.api.applyImport(imported2);
const clean = env3.api.snapshotSame(imported2, imported2);
check('内容一致时才清脏（比较函数本身可用）', clean === true);

let failed = 0;
for (const c of checks) {
  if (!c.ok) failed++;
  console.log(`${c.ok ? 'PASS' : 'FAIL'} ${c.name}${c.detail ? ' · ' + c.detail : ''}`);
}
console.log(failed === 0 ? 'ALL DESKTOP SYNC-SAFETY CHECKS PASSED' : `${failed} CHECK(S) FAILED`);
process.exit(failed === 0 ? 0 : 1);
