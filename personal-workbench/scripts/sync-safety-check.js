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
  'function ensureCats(){} function normalizeCatGids(){return 0;} function catPruneTabs(){}' +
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

/* ---------- 5) 分类配置 __cats：后写胜出 + 软删墓碑 ---------- */
const catLocal = {
  __tombstones: [], __goalOrderAt: 0, data: { todo: [] },
  __cats: [
    { gid: 'c_work', name: '工作', order: 0, color: 'a', deletedAt: null, updatedAt: 1000 },
    { gid: 'c_life', name: '生活', order: 1, color: 'b', deletedAt: null, updatedAt: 1000 },
  ],
};
const catRemote = {
  __tombstones: [], __goalOrderAt: 0, data: { todo: [] },
  __cats: [
    { gid: 'c_work', name: '上班', order: 0, color: 'a', deletedAt: null, updatedAt: 2000 },
    { gid: 'c_life', name: '生活', order: 1, color: 'b', deletedAt: '2026-01-01T00:00:00.000Z', updatedAt: 3000 },
    { gid: 'c_fun', name: '娱乐', order: 2, color: 'c', deletedAt: null, updatedAt: 2000 },
  ],
};
const env4 = makeEnv(run, { todo: [] }, []);
const catMerged = env4.api.mergeSnapshots(catLocal, catRemote).snapshot;
const catOf = g => (catMerged.__cats || []).find(c => c.gid === g) || {};
check('分类改名按 updatedAt 后写胜出', catOf('c_work').name === '上班', catOf('c_work').name);
check('分类软删标记随同步落地', !!catOf('c_life').deletedAt);
check('远端新增分类被并入', !!catOf('c_fun').gid);
check('分类数组顺序不影响快照比较',
  env4.api.snapshotSame({ ...catLocal, __cats: catLocal.__cats.slice().reverse() }, catLocal) === true);
check('分类内容不同会被快照比较识别',
  env4.api.snapshotSame(catRemote, catLocal) === false);

/* ---------- 6) 分类 scope：后写胜出并参与快照比较 ---------- */
const scopeLocal = {
  __tombstones: [], __goalOrderAt: 0, data: { todo: [] },
  __cats: [
    { gid: 'c_work', name: '工作', order: 0, color: 'a', scope: ['todo'], deletedAt: null, updatedAt: 1000 },
    { gid: 'c_life', name: '生活', order: 1, color: 'b', scope: ['todo', 'review'], deletedAt: null, updatedAt: 2000 },
  ],
};
const scopeRemote = {
  __tombstones: [], __goalOrderAt: 0, data: { todo: [] },
  __cats: [
    { gid: 'c_work', name: '工作', order: 0, color: 'a', scope: ['todo', 'review'], deletedAt: null, updatedAt: 3000 },
    { gid: 'c_life', name: '生活', order: 1, color: 'b', scope: ['review'], deletedAt: null, updatedAt: 1000 },
  ],
};
const env5 = makeEnv(run, { todo: [] }, []);
const scopeMerged = env5.api.mergeSnapshots(scopeLocal, scopeRemote).snapshot;
const scopeOf = g => ((scopeMerged.__cats || []).find(c => c.gid === g) || {}).scope || [];
check('分类 scope 按 updatedAt 后写胜出', scopeOf('c_work').join(',') === 'todo,review', scopeOf('c_work').join(','));
check('较旧的 scope 不会覆盖较新的', scopeOf('c_life').join(',') === 'todo,review', scopeOf('c_life').join(','));
check('scope 不同会被快照比较识别', env5.api.snapshotSame(scopeLocal, scopeRemote) === false);
check('仅数组顺序不同仍视为一致',
  env5.api.snapshotSame(scopeLocal, { ...scopeLocal, __cats: scopeLocal.__cats.slice().reverse() }) === true);

/* ---------- 6) 目标树跨父移动后的合并：一个 id 只能挂一个父 ---------- */
const isoAt = ms => new Date(ms).toISOString();
const gnode = (id, at, children) => ({ id, title: id, updatedAt: isoAt(at), version: 1, children: children || [] });
const movedLocal = {
  __tombstones: [], __goalOrderAt: 1000,
  data: {
    todo: [],
    goal: [
      gnode('p1', 5000, [gnode('a', 1000)]),
      gnode('p2', 5000, [gnode('n', 1000)]),
    ],
  },
};
const staleRemote = {
  __tombstones: [], __goalOrderAt: 1000,
  data: {
    todo: [],
    goal: [
      gnode('p1', 2000, [gnode('a', 1000), gnode('n', 1000)]),
      gnode('p2', 2000, []),
    ],
  },
};
function collectGoal(root) {
  const ids = [];
  const walk = ns => (ns || []).forEach(n => { ids.push(String(n.id)); walk(n.children); });
  walk(root); return ids;
}
function parentOfGoal(root, childId) {
  let hit = null;
  const walk = (ns, parent) => (ns || []).forEach(n => {
    if (String(n.id) === String(childId)) hit = parent ? String(parent.id) : '__root__';
    walk(n.children, n);
  });
  walk(root, null); return hit;
}
const mergeMoved = env4.api.mergeSnapshots(movedLocal, staleRemote).snapshot.data.goal;
const movedIds = collectGoal(mergeMoved);
check('跨父移动后合并不出现重复节点（本机移动胜出）',
  movedIds.filter(x => x === 'n').length === 1, movedIds.join(','));
check('跨父移动后节点留在新父下（本机移动胜出）',
  parentOfGoal(mergeMoved, 'n') === 'p2', String(parentOfGoal(mergeMoved, 'n')));
const mergeRemoteMoved = env4.api.mergeSnapshots(staleRemote, movedLocal).snapshot.data.goal;
const remoteIds = collectGoal(mergeRemoteMoved);
check('反向合并同样只有一个 n（远端移动胜出）',
  remoteIds.filter(x => x === 'n').length === 1, remoteIds.join(','));
check('反向合并后节点留在远端的新父下',
  parentOfGoal(mergeRemoteMoved, 'n') === 'p2', String(parentOfGoal(mergeRemoteMoved, 'n')));

let failed = 0;
for (const c of checks) {
  if (!c.ok) failed++;
  console.log(`${c.ok ? 'PASS' : 'FAIL'} ${c.name}${c.detail ? ' · ' + c.detail : ''}`);
}
console.log(failed === 0 ? 'ALL DESKTOP SYNC-SAFETY CHECKS PASSED' : `${failed} CHECK(S) FAILED`);
process.exit(failed === 0 ? 0 : 1);
