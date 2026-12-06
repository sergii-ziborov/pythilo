// Learn progress and lesson code in localStorage across lesson revisions: code written for an
// earlier revision is moved aside and never lost, and passes of an earlier version still count.
import assert from 'node:assert/strict';
import test from 'node:test';
import { draftKey, draftRevision, keepDraft, keptDrafts, migrateDraft, openDraft, passedRevision, readProgressFrom, recordPass, revisionOf, saveDraft, PROGRESS_KEY } from '../lib/learn-progress.ts';

/** A Storage over a Map. With `refuse`, setItem throws as a full localStorage does. */
function memoryStorage(entries = {}) {
  const map = new Map(Object.entries(entries));
  return {
    refuse: false,
    get length() { return map.size; },
    key: index => [...map.keys()][index] ?? null,
    getItem: key => map.has(key) ? map.get(key) : null,
    setItem(key, value) { if (this.refuse) throw new Error('QuotaExceededError'); map.set(key, String(value)); },
    removeItem: key => { map.delete(key); },
    dump: () => Object.fromEntries(map),
  };
}

const OLD = 'for n in [1, 2, 3]:\n    print(n)\n';
const KEY = draftKey('foundations', 'loops');
const lesson = (revision = 1, starter = '# Write your loop here.\n') => ({ course: 'foundations', lesson: 'loops', revision, starter });

test('a lesson without a revision is revision 1', () => {
  assert.equal(revisionOf(undefined), 1);
  assert.equal(revisionOf(2), 2);
  assert.equal(revisionOf('2'), 1);
  assert.equal(revisionOf(0), 1);
});

test('an old draft with no recorded revision opens as revision 1 and keeps its key', () => {
  const storage = memoryStorage({ [KEY]: OLD });
  assert.equal(draftRevision(storage, 'foundations', 'loops'), 1);
  const opened = openDraft(storage, lesson());
  assert.equal(opened.code, OLD);
  assert.deepEqual(opened.migration, { kind: 'none' });
  assert.ok(saveDraft(storage, lesson(), OLD + '# more\n'));
  assert.deepEqual(storage.dump(), { [KEY]: OLD + '# more\n', [`${KEY}@revision`]: '1' });
});

test('a newer revision keeps the old draft aside and starts from the new starter', () => {
  const storage = memoryStorage({ [KEY]: OLD, 'pythilo.learn.draft.v1.foundations/loops-2': 'other lesson' });
  const opened = openDraft(storage, lesson(2));
  assert.equal(opened.code, null);
  assert.deepEqual(opened.migration, { kind: 'moved', kept: { key: `${KEY}@r1`, revision: 1, code: OLD } });
  assert.equal(storage.getItem(KEY), null);
  assert.equal(draftRevision(storage, 'foundations', 'loops'), 2);
  assert.deepEqual(keptDrafts(storage, 'foundations', 'loops'), [{ key: `${KEY}@r1`, revision: 1, code: OLD }]);
  assert.equal(storage.getItem('pythilo.learn.draft.v1.foundations/loops-2'), 'other lesson');
});

test('re-opening after the move does not repeat it or lose either version', () => {
  const storage = memoryStorage({ [KEY]: OLD });
  openDraft(storage, lesson(2));
  assert.deepEqual(openDraft(storage, lesson(2)).migration, { kind: 'none' });
  const fresh = 'for n in range(1, 4):\n    print(n)\n';
  assert.ok(saveDraft(storage, lesson(2), fresh));
  for (let round = 0; round < 3; round++) {
    const opened = openDraft(storage, lesson(2));
    assert.equal(opened.code, fresh);
    assert.deepEqual(opened.migration, { kind: 'none' });
  }
  assert.deepEqual(storage.dump(), { [`${KEY}@r1`]: OLD, [`${KEY}@revision`]: '2', [KEY]: fresh });
});

test('saving before opening still moves the old draft aside first', () => {
  const storage = memoryStorage({ [KEY]: OLD });
  assert.ok(saveDraft(storage, lesson(2), "print('new')\n"));
  assert.equal(storage.getItem(`${KEY}@r1`), OLD);
  assert.equal(storage.getItem(KEY), "print('new')\n");
  // Back to the starter: the draft is forgotten, the kept code is not.
  assert.ok(saveDraft(storage, lesson(2), null));
  assert.deepEqual(storage.dump(), { [`${KEY}@r1`]: OLD, [`${KEY}@revision`]: '2' });
});

test('a draft that is already the new starter is not kept', () => {
  const storage = memoryStorage({ [KEY]: '# New starter\n' });
  const opened = openDraft(storage, lesson(2, '# New starter\n'));
  assert.equal(opened.code, '# New starter\n');
  assert.deepEqual(opened.migration, { kind: 'none' });
  assert.deepEqual(keptDrafts(storage, 'foundations', 'loops'), []);
});

test('a move stopped after copying finishes without duplicates, and different code is kept beside', () => {
  const storage = memoryStorage({ [KEY]: OLD, [`${KEY}@r1`]: OLD });
  assert.equal(openDraft(storage, lesson(2)).migration.kind, 'moved');
  assert.deepEqual(storage.dump(), { [`${KEY}@r1`]: OLD, [`${KEY}@revision`]: '2' });

  const other = memoryStorage({ [KEY]: OLD, [`${KEY}@r1`]: 'print("kept before")\n' });
  assert.deepEqual(openDraft(other, lesson(2)).migration, { kind: 'moved', kept: { key: `${KEY}@r1.2`, revision: 1, code: OLD } });
  assert.deepEqual(keptDrafts(other, 'foundations', 'loops').map(item => item.code), ['print("kept before")\n', OLD]);
});

test('when the browser refuses to keep the old draft, nothing moves and nothing is saved over it', () => {
  const storage = memoryStorage({ [KEY]: OLD });
  storage.refuse = true;
  const opened = openDraft(storage, lesson(2));
  assert.equal(opened.code, null);
  assert.deepEqual(opened.migration, { kind: 'failed', kept: { key: KEY, revision: 1, code: OLD } });
  assert.equal(saveDraft(storage, lesson(2), 'new'), false);
  assert.equal(saveDraft(storage, lesson(2), null), false);
  assert.equal(storage.getItem(KEY), OLD);
  storage.refuse = false;
  assert.equal(openDraft(storage, lesson(2)).migration.kind, 'moved');
  assert.equal(storage.getItem(`${KEY}@r1`), OLD);
});

test('later revisions keep each earlier draft, oldest first', () => {
  const storage = memoryStorage({ [KEY]: OLD });
  openDraft(storage, lesson(2));
  saveDraft(storage, lesson(2), "print('second')\n");
  assert.deepEqual(openDraft(storage, lesson(3, '# Third\n')).migration, { kind: 'moved', kept: { key: `${KEY}@r2`, revision: 2, code: "print('second')\n" } });
  assert.deepEqual(keptDrafts(storage, 'foundations', 'loops').map(item => [item.revision, item.code]), [[1, OLD], [2, "print('second')\n"]]);
});

test('code replaced in the editor is kept once and never over other kept code', () => {
  const storage = memoryStorage();
  const first = keepDraft(storage, 'foundations', 'loops', 2, 'a');
  assert.deepEqual(keepDraft(storage, 'foundations', 'loops', 2, 'a'), first);
  assert.equal(keepDraft(storage, 'foundations', 'loops', 2, 'b').key, `${KEY}@r2.2`);
  assert.deepEqual(keptDrafts(storage, 'foundations', 'loops').map(item => item.code), ['a', 'b']);
});

test('a pass recorded before revisions counts as passed at revision 1', () => {
  const storage = memoryStorage({ [PROGRESS_KEY]: JSON.stringify({ 'foundations/loops': { passed: 1000 }, 'foundations/lists': { passed: 2000 } }) });
  const progress = readProgressFrom(storage);
  assert.equal(passedRevision(progress, 'foundations', 'loops'), 1);
  assert.equal(passedRevision(progress, 'foundations', 'dicts'), null);
  assert.equal(passedRevision(null, 'foundations', 'loops'), null);
});

test('passing the new version updates the record and keeps the rest', () => {
  const storage = memoryStorage({ [PROGRESS_KEY]: JSON.stringify({ 'foundations/loops': { passed: 1000 }, 'foundations/lists': { passed: 2000 } }) });
  recordPass(storage, 'foundations', 'loops', 2, 3000);
  assert.deepEqual(readProgressFrom(storage), { 'foundations/loops': { passed: 3000, revision: 2 }, 'foundations/lists': { passed: 2000 } });
  // An older copy of the lesson never lowers the record.
  recordPass(storage, 'foundations', 'loops', 1, 4000);
  assert.deepEqual(readProgressFrom(storage)['foundations/loops'], { passed: 4000, revision: 2 });
});

test('a stale tab cannot write or reset a newer draft, even after the new tab resets', () => {
  const storage = memoryStorage();
  assert.ok(saveDraft(storage, lesson(2), ''));
  assert.equal(openDraft(storage, lesson(2)).code, '');
  assert.equal(openDraft(storage, lesson()).code, null);
  assert.equal(saveDraft(storage, lesson(), OLD), false);
  assert.equal(saveDraft(storage, lesson(), null), false);
  assert.equal(openDraft(storage, lesson(2)).code, '');
  assert.ok(saveDraft(storage, lesson(2), null));
  assert.equal(saveDraft(storage, lesson(), OLD), false);
  assert.equal(draftRevision(storage, 'foundations', 'loops'), 2);
  assert.deepEqual(keptDrafts(storage, 'foundations', 'loops').map(item => item.code), [OLD]);
});
