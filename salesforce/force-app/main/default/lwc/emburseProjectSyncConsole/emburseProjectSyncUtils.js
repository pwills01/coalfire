// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
// Pure helpers of the Allocation Sync console: wording, selection rules and row building. No platform imports, so Jest can test them directly.

export const TERMINAL_STATUSES = ['COMPLETED', 'COMPLETED_WITH_ERRORS', 'FAILED', 'CONFLICT', 'UNKNOWN'];
/** Retry class that the Apex classification gives to items a retry can fix (an Emburse error or no answer). */
export const RETRYABLE = 'RETRYABLE';
/** Used until the settings arrive; the real limit is Max_Milestones_Per_Run__c (Mule accepts at most 200 ids). */
export const DEFAULT_MAX_MILESTONES = 200;
/** Rows per page of the milestone list (Apex accepts at most 100). */
export const PAGE_SIZE = 50;

// The console is a repair tool: milestones sync by themselves, so the list only holds the ones that did not (failed, held or skipped).
export const SYNC_FILTER_OPTIONS = [
    { label: 'All that need attention', value: 'ALL' },
    { label: 'Failed', value: 'FAILED' },
    { label: 'Held (needs a data fix)', value: 'HELD' },
    { label: 'Skipped', value: 'SKIPPED' },
    { label: 'Sent with a data gap', value: 'GAP' }
];

export const OUTCOME_FILTER_OPTIONS = [
    { label: 'All results', value: 'ALL' },
    { label: 'Failed', value: 'FAILED' },
    { label: 'Held', value: 'HELD' },
    { label: 'Skipped', value: 'SKIPPED' },
    { label: 'Synced to Emburse', value: 'SENT' },
    { label: 'Closed in Emburse', value: 'CLOSED' },
    { label: 'Unchanged', value: 'UNCHANGED' }
];

const STATUS_LABELS = {
    QUEUED: 'Waiting to start',
    RUNNING: 'Running',
    COMPLETED: 'Completed',
    COMPLETED_WITH_ERRORS: 'Completed with issues',
    FAILED: 'Failed',
    CONFLICT: 'Not started (another sync was running)',
    UNKNOWN: 'Status unknown'
};

const OUTCOME_LABELS = {
    SENT: 'Synced to Emburse',
    CLOSED: 'Closed in Emburse',
    WOULD_SEND: 'Ready to send',
    WOULD_CLOSE: 'Ready to close',
    UNCHANGED: 'Unchanged',
    HELD: 'Held',
    SKIPPED: 'Skipped',
    FAILED: 'Failed'
};

const RETRY_LABELS = {
    RETRYABLE: 'Can be retried',
    DATA_FIX: 'Needs a data fix',
    BLOCKED: 'Blocked'
};

const REASON_MEANINGS = {
    KEY_MISSING: 'No allocation key could be built for this milestone. Contact your administrator.',
    CLIENT_MISSING: 'The project of the milestone has no customer (account). Fill it in, then sync again.',
    TYPE_UNKNOWN: 'The project type is neither Customer Project nor Internal, so the allocation type is unknown. Fix the project type, then sync again.',
    APPROVER_MISSING: 'The milestone has no expense report approver. Fill it in, then sync again.',
    APPROVER_OMITTED: 'Sent without an approver: the milestone has no expense report approver, or the approver has no Employee ID. Fix it, then sync again to add the approver.',
    NOT_REVENUE_MILESTONE: 'Only revenue milestones are synced. This milestone name does not end with "Revenue Milestone".',
    MILESTONE_NOT_FOUND: 'The milestone was not found in Certinia.',
    PERSON_NOT_IN_EMBURSE: 'The approver or project manager has no active person in Emburse. The data must be fixed in Emburse or Certinia.',
    RESOURCE_ID_MISSING: 'Sent, but an assigned resource has no Employee ID, so that person is not on the allocation. Fill in the Employee ID on the resource, then sync again.',
    REOPEN_NOT_CONFIRMED: 'The milestone was closed in Emburse and is open again. Reopening is not confirmed yet, so nothing was sent.',
    NOT_OPEN_NOT_SENT: 'The milestone is not open for expenses, so it was not sent.',
    WRITE_DISABLED: 'Writing to Emburse is switched off in the integration, so nothing was sent.',
    NO_RESULT: 'Emburse gave no answer for this allocation. A retry can fix it.'
};

const SYNC_BADGE_THEMES = {
    Synced: 'slds-theme_success',
    'Closed in Emburse': 'slds-theme_success',
    Failed: 'slds-theme_error',
    Held: 'slds-theme_warning',
    Queued: 'slds-theme_info'
};

/**
 * @param {string} status a run status
 * @returns {boolean} true when the status is final
 */
export function isTerminalStatus(status) {
    return TERMINAL_STATUSES.includes(status);
}

/**
 * @param {*} error an Apex or JavaScript error
 * @returns {string} a message that is safe to show in a toast
 */
export function reduceError(error) {
    if (!error) {
        return 'Unknown error.';
    }
    if (error.body && typeof error.body.message === 'string') {
        return error.body.message;
    }
    if (Array.isArray(error.body) && error.body.length > 0 && error.body[0].message) {
        return error.body[0].message;
    }
    if (typeof error.message === 'string') {
        return error.message;
    }
    return 'Unknown error.';
}

/**
 * @param {string} status run status as stored
 * @returns {string} business wording
 */
export function statusLabel(status) {
    return STATUS_LABELS[status] || status || '';
}

/**
 * @param {string} outcome item outcome as stored
 * @returns {string} business wording
 */
export function outcomeLabel(outcome) {
    return OUTCOME_LABELS[outcome] || outcome || '';
}

/**
 * @param {string} retryClass RETRYABLE, DATA_FIX, BLOCKED or NONE
 * @returns {string} business wording; empty for NONE or blank
 */
export function retryClassLabel(retryClass) {
    return RETRY_LABELS[retryClass] || '';
}

/**
 * @param {string} code reason code of an item
 * @returns {string} plain explanation; empty for codes that are Emburse messages
 */
export function reasonMeaning(code) {
    return REASON_MEANINGS[code] || '';
}

/**
 * @param {string} syncStatus value of Emburse_Allocation_Sync_Status__c
 * @returns {string} SLDS badge classes
 */
export function syncBadgeClass(syncStatus) {
    return `slds-badge ${SYNC_BADGE_THEMES[syncStatus] || ''}`.trim();
}

/**
 * @param {string} status a run status
 * @returns {string} SLDS badge classes for the run status
 */
export function runBadgeClass(status) {
    let theme = 'slds-theme_warning';
    if (status === 'COMPLETED') {
        theme = 'slds-theme_success';
    } else if (status === 'FAILED' || status === 'CONFLICT') {
        theme = 'slds-theme_error';
    } else if (status === 'QUEUED' || status === 'RUNNING') {
        theme = 'slds-theme_info';
    }
    return `slds-badge ${theme}`;
}

/**
 * @param {number} seconds run duration
 * @returns {string} short text, empty when unknown
 */
export function durationText(seconds) {
    if (seconds === null || seconds === undefined || Number.isNaN(Number(seconds))) {
        return '';
    }
    const total = Math.max(0, Math.round(Number(seconds)));
    if (total < 60) {
        return `${total} s`;
    }
    const minutes = Math.floor(total / 60);
    const rest = total % 60;
    return rest === 0 ? `${minutes} min` : `${minutes} min ${rest} s`;
}

/**
 * @param {object} run a RunDto
 * @returns {{key: string, label: string, value: number}[]} one tile per count, zero for missing values
 */
export function countTiles(run) {
    if (!run) {
        return [];
    }
    const value = (number) => (number === null || number === undefined ? 0 : number);
    // The ready-to-send and ready-to-close tiles only exist when the backend does not write: show them only when they are not zero.
    return [
        { key: 'received', label: 'Milestones in this run', value: value(run.received) },
        { key: 'sentCount', label: 'Synced to Emburse', value: value(run.sentCount) },
        { key: 'closedCount', label: 'Closed in Emburse', value: value(run.closedCount) },
        { key: 'wouldSendCount', label: 'Ready to send', value: value(run.wouldSendCount) },
        { key: 'wouldCloseCount', label: 'Ready to close', value: value(run.wouldCloseCount) },
        { key: 'unchangedCount', label: 'Unchanged', value: value(run.unchangedCount) },
        { key: 'heldCount', label: 'Held', value: value(run.heldCount) },
        { key: 'skippedCount', label: 'Skipped', value: value(run.skippedCount) },
        { key: 'failedCount', label: 'Failed', value: value(run.failedCount) }
    ].filter((tile) => !['wouldSendCount', 'wouldCloseCount'].includes(tile.key) || tile.value > 0);
}

/**
 * @param {object} run a RunDto
 * @returns {string} one sentence for the Status tab
 */
export function describeRun(run) {
    if (!run) {
        return '';
    }
    const value = (number) => (number === null || number === undefined ? 0 : number);
    const kind = 'Sync';
    if (!isTerminalStatus(run.status)) {
        return `${kind} ${run.name} is ${statusLabel(run.status).toLowerCase()}. This page refreshes by itself.`;
    }
    if (run.status === 'CONFLICT') {
        return `${kind} ${run.name} did not start because another sync was already running.`;
    }
    if (run.status === 'FAILED' || run.status === 'UNKNOWN') {
        return `${kind} ${run.name} ended with status ${statusLabel(run.status).toLowerCase()}.`;
    }
    const sent = value(run.sentCount) + value(run.closedCount) + value(run.wouldSendCount) + value(run.wouldCloseCount);
    const attention = value(run.heldCount) + value(run.failedCount);
    return `${kind} ${run.name}: ${sent} of ${value(run.received)} milestones synced, ${value(run.unchangedCount)} unchanged, ${attention} need attention.`;
}

/**
 * Applies the checkboxes of one page to the selection kept across pages, never going over the limit.
 * @param {string[]} selected ids selected before this page change
 * @param {string[]} pageIds ids of the rows on the page that can be selected
 * @param {string[]} checkedOnPage ids of those rows that are checked now
 * @param {number} max largest allowed selection
 * @returns {{selected: string[], limited: boolean}} the new selection and whether the limit cut it
 */
export function applySelection(selected, pageIds, checkedOnPage, max) {
    const onPage = new Set(pageIds);
    const kept = (selected || []).filter((id) => !onPage.has(id));
    const result = [...kept];
    let limited = false;
    pageIds.forEach((id) => {
        if (!checkedOnPage.includes(id)) {
            return;
        }
        if (result.length >= max) {
            limited = true;
            return;
        }
        result.push(id);
    });
    return { selected: result, limited };
}

/**
 * Milestone ids of the selected items that a retry can fix. Items that need a data fix or are blocked are left out.
 * @param {object[]} items ItemDto list
 * @param {string[]} selectedItemIds selected item ids
 * @returns {string[]} unique milestone ids
 */
export function retryableMilestoneIds(items, selectedItemIds) {
    const wanted = new Set(selectedItemIds || []);
    const ids = new Set();
    (items || []).forEach((item) => {
        if (wanted.has(item.itemId) && item.retryClass === RETRYABLE && item.milestoneId) {
            ids.add(item.milestoneId);
        }
    });
    return [...ids];
}

/**
 * Builds the rows of the milestone table for the template.
 * @param {object[]} rows MilestoneRowDto list
 * @param {string[]} selected ids selected across pages
 * @returns {object[]} rows with checked, disabled, badge class and the note text
 */
export function buildMilestoneRows(rows, selected) {
    const chosen = new Set(selected || []);
    return (rows || []).map((row) => ({
        ...row,
        checked: row.canSync === true && chosen.has(row.milestoneId),
        disabled: row.canSync !== true,
        badgeClass: syncBadgeClass(row.syncStatus),
        note: row.canSync === true ? reasonMeaning(row.syncMessage) || row.syncMessage || '' : row.blockReason || row.syncMessage || '',
        checkboxLabel: `Select ${row.name || 'milestone'}`
    }));
}

/**
 * @param {object[]} items ItemDto list
 * @returns {object[]} rows for the items table with wording added
 */
export function buildItemRows(items) {
    return (items || []).map((item) => ({
        ...item,
        outcomeText: outcomeLabel(item.outcome),
        retryText: retryClassLabel(item.retryClass),
        meaning: reasonMeaning(item.reason)
    }));
}
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync

/**
 * Appends the rows of a newly loaded page to the rows already shown; a milestone that is already shown is not added again.
 * @param {object[]} current rows shown now
 * @param {object[]} incoming rows of the page just loaded
 * @returns {object[]} the combined list
 */
export function mergeRows(current, incoming) {
    const shown = new Set((current || []).map((row) => row.milestoneId));
    const added = (incoming || []).filter((row) => !shown.has(row.milestoneId));
    return [...(current || []), ...added];
}
