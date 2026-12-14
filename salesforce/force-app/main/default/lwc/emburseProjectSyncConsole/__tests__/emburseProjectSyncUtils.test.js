// Jest tests of the Allocation Sync helpers. Written locally; NOT executed (no Jest setup exists in this folder yet).
// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
import {
    applySelection,
    mergeRows,
    buildItemRows,
    buildMilestoneRows,
    countTiles,
    describeRun,
    durationText,
    isTerminalStatus,
    outcomeLabel,
    reasonMeaning,
    reduceError,
    retryClassLabel,
    retryableMilestoneIds,
    runBadgeClass,
    statusLabel,
    syncBadgeClass,
    SYNC_FILTER_OPTIONS
} from '../emburseProjectSyncUtils';

describe('wording', () => {
    it('words run statuses, outcomes and retry classes', () => {
        expect(statusLabel('COMPLETED_WITH_ERRORS')).toBe('Completed with issues');
        expect(statusLabel('SOMETHING_NEW')).toBe('SOMETHING_NEW');
        expect(outcomeLabel('WOULD_SEND')).toBe('Ready to send');
        expect(retryClassLabel('RETRYABLE')).toBe('Can be retried');
        expect(retryClassLabel('NONE')).toBe('');
        expect(reasonMeaning('KEY_MISSING')).toContain('allocation key');
        expect(reasonMeaning('Emburse said no')).toBe('');
        expect(reasonMeaning('CLIENT_MISSING')).toContain('customer');
        expect(reasonMeaning('NOT_REVENUE_MILESTONE')).toContain('Revenue Milestone');
        expect(reasonMeaning('TYPE_UNKNOWN')).toContain('project type');
        expect(reasonMeaning('APPROVER_MISSING')).toContain('approver');
        expect(reasonMeaning('APPROVER_OMITTED')).toContain('Sent without an approver');
    });

    it('knows the final statuses', () => {
        ['COMPLETED', 'COMPLETED_WITH_ERRORS', 'FAILED', 'CONFLICT', 'UNKNOWN'].forEach((s) => expect(isTerminalStatus(s)).toBe(true));
        ['QUEUED', 'RUNNING', undefined].forEach((s) => expect(isTerminalStatus(s)).toBe(false));
    });

    it('picks badge classes', () => {
        expect(syncBadgeClass('Synced')).toBe('slds-badge slds-theme_success');
        expect(syncBadgeClass('Closed in Emburse')).toBe('slds-badge slds-theme_success');
        expect(syncBadgeClass('Failed')).toBe('slds-badge slds-theme_error');
        expect(syncBadgeClass('Held')).toBe('slds-badge slds-theme_warning');
        expect(syncBadgeClass('Not Synced')).toBe('slds-badge');
        expect(runBadgeClass('COMPLETED')).toContain('slds-theme_success');
        expect(runBadgeClass('RUNNING')).toContain('slds-theme_info');
        expect(runBadgeClass('FAILED')).toContain('slds-theme_error');
        expect(runBadgeClass('COMPLETED_WITH_ERRORS')).toContain('slds-theme_warning');
    });
});

describe('reduceError and durationText', () => {
    it('reads Apex, array and plain errors', () => {
        expect(reduceError({ body: { message: 'Apex says no' } })).toBe('Apex says no');
        expect(reduceError({ body: [{ message: 'first' }] })).toBe('first');
        expect(reduceError({ message: 'plain' })).toBe('plain');
        expect(reduceError(undefined)).toBe('Unknown error.');
    });

    it('formats durations', () => {
        expect(durationText(45)).toBe('45 s');
        expect(durationText(120)).toBe('2 min');
        expect(durationText(135)).toBe('2 min 15 s');
        expect(durationText(null)).toBe('');
    });
});

describe('countTiles and describeRun', () => {
    it('gives seven tiles with zero for missing counts and no would-send tiles', () => {
        const tiles = countTiles({ received: 10, sentCount: 7, failedCount: 1 });
        expect(tiles).toHaveLength(7);
        expect(tiles.find((t) => t.key === 'sentCount').value).toBe(7);
        expect(tiles.find((t) => t.key === 'heldCount').value).toBe(0);
        expect(countTiles(undefined)).toEqual([]);
    });

    it('shows the would-send tiles only when a backend check-only run produced them', () => {
        expect(countTiles({ received: 2, sentCount: 2 }).map((t) => t.key)).not.toContain('wouldSendCount');
        expect(countTiles({ received: 2, wouldSendCount: 2 }).map((t) => t.key)).toContain('wouldSendCount');
    });

    it('describes running, conflict, failed and finished runs', () => {
        expect(describeRun({ name: 'EPSR-00001', status: 'RUNNING', dryRun: false })).toContain('refreshes by itself');
        expect(describeRun({ name: 'EPSR-00001', status: 'CONFLICT' })).toContain('did not start');
        expect(describeRun({ name: 'EPSR-00001', status: 'FAILED' })).toContain('failed');
        const done = describeRun({ name: 'EPSR-00001', status: 'COMPLETED_WITH_ERRORS', dryRun: true, received: 5, wouldSendCount: 3, heldCount: 1, failedCount: 1 });
        expect(done).toContain('Sync EPSR-00001');
        expect(done.toLowerCase()).not.toContain('dry run');
        expect(done).toContain('milestones synced');
        expect(done).toContain('3 of 5 milestones synced');
        expect(done).toContain('2 need attention');
    });
});

describe('mergeRows', () => {
    it('appends the rows of the next page and skips the ones already shown', () => {
        const merged = mergeRows([{ milestoneId: 'a' }, { milestoneId: 'b' }], [{ milestoneId: 'b' }, { milestoneId: 'c' }]);

        expect(merged.map((row) => row.milestoneId)).toEqual(['a', 'b', 'c']);
    });

    it('handles empty input', () => {
        expect(mergeRows(undefined, [{ milestoneId: 'a' }])).toHaveLength(1);
        expect(mergeRows([{ milestoneId: 'a' }], undefined)).toHaveLength(1);
    });
});

describe('applySelection', () => {
    it('adds the checked rows of the page and keeps other pages', () => {
        const result = applySelection(['a', 'z'], ['b', 'c'], ['b'], 10);
        expect(result.selected).toEqual(['a', 'z', 'b']);
        expect(result.limited).toBe(false);
    });

    it('removes the unchecked rows of the page', () => {
        const result = applySelection(['a', 'b'], ['a', 'b'], ['b'], 10);
        expect(result.selected).toEqual(['b']);
    });

    it('never goes over the limit and says so', () => {
        const result = applySelection([], ['a', 'b', 'c'], ['a', 'b', 'c'], 2);
        expect(result.selected).toEqual(['a', 'b']);
        expect(result.limited).toBe(true);
    });

    it('does not report a limit when the selection fits exactly', () => {
        const result = applySelection([], ['a', 'b'], ['a', 'b'], 2);
        expect(result.selected).toEqual(['a', 'b']);
        expect(result.limited).toBe(false);
    });
});

describe('retryableMilestoneIds', () => {
    const items = [
        { itemId: 'i1', milestoneId: 'm1', retryClass: 'RETRYABLE' },
        { itemId: 'i2', milestoneId: 'm2', retryClass: 'DATA_FIX' },
        { itemId: 'i3', milestoneId: 'm3', retryClass: 'BLOCKED' },
        { itemId: 'i4', milestoneId: 'm1', retryClass: 'RETRYABLE' },
        { itemId: 'i5', milestoneId: null, retryClass: 'RETRYABLE' },
        { itemId: 'i6', milestoneId: 'm6', retryClass: 'RETRYABLE' }
    ];

    it('keeps only selected retryable items, once per milestone', () => {
        expect(retryableMilestoneIds(items, ['i1', 'i2', 'i3', 'i4', 'i5'])).toEqual(['m1']);
    });

    it('returns nothing when no retryable item is selected', () => {
        expect(retryableMilestoneIds(items, ['i2', 'i3'])).toEqual([]);
        expect(retryableMilestoneIds(items, [])).toEqual([]);
    });
});

describe('row builders', () => {
    it('marks rows that cannot sync as disabled and never checked', () => {
        const rows = buildMilestoneRows(
            [
                { milestoneId: 'm1', name: 'M1', canSync: true, syncStatus: 'Failed', syncMessage: 'old error' },
                { milestoneId: 'm2', name: 'M2', canSync: false, blockReason: 'Allocation key missing', syncStatus: 'Not Synced' }
            ],
            ['m1', 'm2']
        );
        expect(rows[0].checked).toBe(true);
        expect(rows[0].disabled).toBe(false);
        expect(rows[0].note).toBe('old error');
        expect(rows[1].checked).toBe(false);
        expect(rows[1].disabled).toBe(true);
        expect(rows[1].note).toBe('Allocation key missing');
        expect(rows[1].checkboxLabel).toBe('Select M2');
    });

    it('adds wording to item rows', () => {
        const rows = buildItemRows([{ itemId: 'i1', outcome: 'HELD', retryClass: 'DATA_FIX', reason: 'CLIENT_MISSING' }]);
        expect(rows[0].outcomeText).toBe('Held');
        expect(rows[0].retryText).toBe('Needs a data fix');
        expect(rows[0].meaning).toContain('customer');
    });
});

describe('repair list filter', () => {
    it('offers only the milestones that did not sync', () => {
        expect(SYNC_FILTER_OPTIONS.map((o) => o.value)).toEqual(['ALL', 'FAILED', 'HELD', 'SKIPPED', 'GAP']);
        expect(SYNC_FILTER_OPTIONS[0].label).toBe('All that need attention');
    });
});
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync
