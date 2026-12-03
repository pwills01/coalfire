// Jest tests of the pure helpers. Written locally; NOT executed (no Jest setup exists in this folder yet).
import {
    MAX_REPORT_IDS,
    COUNT_DEFINITIONS,
    describeRun,
    durationText,
    isTerminalStatus,
    parseExceptions,
    parseIdList,
    reasonMeaning,
    reduceError,
    splitDays,
    statusLabel,
    statusListText,
    validateFilterIds,
    validateReportIds
} from '../emburseImportUtils';

describe('parseIdList', () => {
    it('trims, upper-cases and de-duplicates ids separated by commas, blanks and new lines', () => {
        const { ids, invalid } = parseIdList(' pr0053897312, AB12\nab12;cd34 \t');
        expect(ids).toEqual(['PR0053897312', 'AB12', 'CD34']);
        expect(invalid).toEqual([]);
    });

    it('reports values that are not alphanumeric', () => {
        const { ids, invalid } = parseIdList('PR1, PR-2, pr 3 ?');
        expect(ids).toEqual(['PR1', 'PR', '3']);
        expect(invalid).toEqual(['PR-2', '?']);
    });

    it('returns empty lists for blank or non-string input', () => {
        expect(parseIdList('')).toEqual({ ids: [], invalid: [] });
        expect(parseIdList(null)).toEqual({ ids: [], invalid: [] });
        expect(parseIdList(undefined)).toEqual({ ids: [], invalid: [] });
    });
});

describe('validateReportIds', () => {
    it('accepts one to twenty ids', () => {
        expect(validateReportIds('PR1')).toBe('');
        const twenty = Array.from({ length: MAX_REPORT_IDS }, (_, i) => `PR${i + 1}`).join(',');
        expect(validateReportIds(twenty)).toBe('');
    });

    it('rejects empty input', () => {
        expect(validateReportIds('  ,\n ')).toBe('Enter at least one Emburse report id.');
    });

    it('rejects more than twenty ids', () => {
        const tooMany = Array.from({ length: MAX_REPORT_IDS + 1 }, (_, i) => `PR${i + 1}`).join(',');
        expect(validateReportIds(tooMany)).toBe('Enter at most 20 Emburse report ids per request.');
    });

    it('rejects invalid characters and names the first one', () => {
        expect(validateReportIds('PR1, PR-2')).toBe('Report ids may contain letters and digits only: PR-2');
    });
});

describe('validateFilterIds', () => {
    it('allows blank, dots, underscores and hyphens', () => {
        expect(validateFilterIds('', 'Project keys')).toBe('');
        expect(validateFilterIds('91924 prj-1.a_b', 'Project keys')).toBe('');
    });

    it('rejects other characters', () => {
        expect(validateFilterIds('A$B', 'Employee ids')).toBe(
            'Employee ids may contain letters, digits and . _ - only: A$B'
        );
    });
});

describe('isTerminalStatus', () => {
    it.each(['COMPLETED', 'COMPLETED_WITH_ERRORS', 'FAILED', 'CONFLICT', 'UNKNOWN'])('%s is final', (status) => {
        expect(isTerminalStatus(status)).toBe(true);
    });

    it.each(['QUEUED', 'RUNNING', '', undefined])('%s is not final', (status) => {
        expect(isTerminalStatus(status)).toBe(false);
    });
});

describe('parseExceptions', () => {
    it('maps the JSON array to datatable rows with an id', () => {
        const rows = parseExceptions('[{"lineKey":"L1-1","outcome":"REJECTED","reason":"NO_RESOURCE"},{"lineKey":"L2-1"}]');
        expect(rows).toEqual([
            { id: '0', lineKey: 'L1-1', outcome: 'REJECTED', reason: 'NO_RESOURCE' },
            { id: '1', lineKey: 'L2-1', outcome: '', reason: '' }
        ]);
    });

    it('returns an empty list for blank, broken or non-array JSON', () => {
        expect(parseExceptions(undefined)).toEqual([]);
        expect(parseExceptions('')).toEqual([]);
        expect(parseExceptions('{not json')).toEqual([]);
        expect(parseExceptions('{"a":1}')).toEqual([]);
    });
});

describe('reduceError', () => {
    it('reads an Apex error body', () => {
        expect(reduceError({ body: { message: 'A run is already in progress.' } })).toBe('A run is already in progress.');
    });

    it('reads an array body and a plain JavaScript error', () => {
        expect(reduceError({ body: [{ message: 'first' }] })).toBe('first');
        expect(reduceError(new Error('boom'))).toBe('boom');
    });

    it('falls back for unknown input', () => {
        expect(reduceError(undefined)).toBe('Unknown error.');
        expect(reduceError({})).toBe('Unknown error.');
    });
});

describe('splitDays', () => {
    it('returns valid codes in week order and drops unknown ones', () => {
        expect(splitDays('fri, mon,XYZ,tue')).toEqual(['MON', 'TUE', 'FRI']);
        expect(splitDays(undefined)).toEqual([]);
    });
});

describe('statusLabel and statusListText', () => {
    it('turns run statuses into business wording', () => {
        expect(statusLabel('COMPLETED_WITH_ERRORS')).toBe('Completed with issues');
        expect(statusLabel('QUEUED')).toBe('Waiting to start');
        expect(statusLabel('SOMETHING_NEW')).toBe('SOMETHING_NEW');
        expect(statusLabel(undefined)).toBe('');
    });

    it('lists the configured statuses and falls back to Approved', () => {
        expect(statusListText('Approved,Paid')).toBe('Approved, Paid');
        expect(statusListText(' Approved , , Partially Paid ')).toBe('Approved, Partially Paid');
        expect(statusListText('')).toBe('Approved');
        expect(statusListText(null)).toBe('Approved');
    });
});

describe('business wording of a run', () => {
    it('defines every number of the Status tab with a caption and an explanation', () => {
        expect(COUNT_DEFINITIONS.map((definition) => definition.label)).toEqual([
            'Received',
            'Created',
            'Updated',
            'Already in Certinia',
            'Corrected',
            'Left out on purpose',
            'Needs attention',
            'Failed'
        ]);
        COUNT_DEFINITIONS.forEach((definition) => {
            expect(definition.caption.length).toBeGreaterThan(0);
            expect(definition.help.length).toBeGreaterThan(20);
            expect(definition.help).not.toContain('Mule');
        });
    });

    it('explains reason codes in plain words and falls back for unknown ones', () => {
        expect(reasonMeaning('RESOURCE_NOT_FOUND')).toContain('not a Resource in Certinia');
        expect(reasonMeaning('MILESTONE_FILTER')).toContain('milestone filter');
        expect(reasonMeaning('SALESFORCE_USER_NOT_FOUND')).toContain('no Salesforce user linked');
        expect(reasonMeaning('SALESFORCE_USER_INACTIVE')).toContain('inactive');
        expect(reasonMeaning('CERTINIA_SOMETHING')).toContain('Certinia refused');
        expect(reasonMeaning('NEW_CODE')).toBe('Technical reason: NEW_CODE.');
        expect(reasonMeaning('')).toBe('');
    });

    it('summarises a finished run in one sentence', () => {
        expect(
            describeRun({ status: 'COMPLETED', received: 125, createdCount: 32, excluded: 93, rejected: 0, failed: 0 })
        ).toBe('Emburse sent 125 expenses: 32 created in Certinia, 93 left out on purpose.');
        expect(describeRun({ status: 'COMPLETED_WITH_ERRORS', received: 10, createdCount: 7, rejected: 2, failed: 1 })).toBe(
            'Emburse sent 10 expenses: 7 created in Certinia, 2 need attention, 1 failed.'
        );
        expect(describeRun({ status: 'RUNNING', received: 0 })).toContain('still running');
        expect(describeRun({ status: 'FAILED', received: 0 })).toContain('did not run');
    });
});

describe('durationText', () => {
    it('writes a run duration in plain words', () => {
        expect(durationText(0)).toBe('0 sec');
        expect(durationText(45)).toBe('45 sec');
        expect(durationText(60)).toBe('1 min');
        expect(durationText(64)).toBe('1 min 4 sec');
        expect(durationText(436)).toBe('7 min 16 sec');
        expect(durationText(3600)).toBe('1 hr');
        expect(durationText(3725)).toBe('1 hr 2 min');
    });

    it('returns empty text when there is no usable duration', () => {
        expect(durationText(null)).toBe('');
        expect(durationText(undefined)).toBe('');
        expect(durationText(-5)).toBe('');
        expect(durationText('abc')).toBe('');
    });
});
