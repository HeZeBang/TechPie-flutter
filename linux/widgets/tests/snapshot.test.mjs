// Run: node --test linux/widgets/tests/snapshot.test.mjs
import assert from 'node:assert/strict';
import {test} from 'node:test';

import {remaining, upcoming, urgency} from '../common/snapshot.mjs';

test('urgency classifies overdue, urgent, soon, and normal deadlines', () => {
    const now = 1_700_000_000;
    assert.equal(urgency(now - 60, now), 'normal');
    assert.equal(urgency(now, now), 'normal');
    assert.equal(urgency(now + 1, now), 'urgent');
    assert.equal(urgency(now + 12 * 3600, now), 'urgent');
    assert.equal(urgency(now + 12 * 3600 + 1, now), 'soon');
    assert.equal(urgency(now + 36 * 3600, now), 'soon');
    assert.equal(urgency(now + 36 * 3600 + 1, now), 'normal');
});

test('upcoming filters expired items, sorts by dueAt then id, and respects limit', () => {
    const now = 1_700_000_000;
    const snapshot = {
        schemaVersion: 1,
        writtenAt: now,
        items: [
            {id: 'past', kind: 'assignment', title: 'Expired', course: '', dueAt: now - 1},
            {id: 'b', kind: 'assignment', title: 'Second', course: 'CS100', dueAt: now + 7200},
            {id: 'a', kind: 'exam', title: 'First', course: 'MATH100', dueAt: now + 7200},
            {id: 'c', kind: 'assignment', title: 'Later', course: '', dueAt: now + 10800},
        ],
    };
    assert.deepEqual(
        upcoming(snapshot, now, 2).map(item => item.id),
        ['a', 'b'],
    );
    assert.deepEqual(
        upcoming(snapshot, now, snapshot.items.length).map(item => item.id),
        ['a', 'b', 'c'],
    );
});

test('remaining formats sub-hour, hour, and day+hour intervals', () => {
    const now = 1_700_000_000;
    assert.equal(remaining(now - 1, now), '');
    assert.equal(remaining(now + 1800, now), '<1h');
    assert.equal(remaining(now + 5 * 3600, now), '5h');
    assert.equal(remaining(now + 30 * 3600, now), '1d 6h');
});
