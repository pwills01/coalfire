// Pure helpers of the emburseImportConsole (CRTN-234/245). No Salesforce imports, so they are easy to unit test.
// The Apex service (EmburseImportService) repeats every rule and is the authority; this module only gives early feedback.

export const MAX_REPORT_IDS = 20;
export const TERMINAL_STATUSES = ['COMPLETED', 'COMPLETED_WITH_ERRORS', 'FAILED', 'CONFLICT', 'UNKNOWN'];
export const DAY_CODES = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

const SEPARATORS = /[,;\s]+/;
const REPORT_ID_PATTERN = /^[A-Z0-9]{1,40}$/;
const FILTER_ID_PATTERN = /^[A-Z0-9._-]{1,40}$/;

/**
 * Splits, trims, upper-cases and de-duplicates a list of ids typed by the user.
 * @param {string} rawText text separated by commas, semicolons, blanks or new lines
 * @param {RegExp} pattern allowed shape of one (upper-cased) id
 * @returns {{ids: string[], invalid: string[]}} valid ids in order and the values that do not match
 */
export function parseIdList(rawText, pattern = REPORT_ID_PATTERN) {
    const ids = [];
    const invalid = [];
    if (typeof rawText !== 'string') {
        return { ids, invalid };
    }
    rawText
        .split(SEPARATORS)
        .map((token) => token.trim().toUpperCase())
        .filter((token) => token.length > 0)
        .forEach((token) => {
            if (!pattern.test(token)) {
                if (!invalid.includes(token)) {
                    invalid.push(token);
                }
            } else if (!ids.includes(token)) {
                ids.push(token);
            }
        });
    return { ids, invalid };
}

/**
 * @param {string} rawText the report id box
 * @returns {string} an error message, or an empty string when the input is valid
 */
export function validateReportIds(rawText) {
    const { ids, invalid } = parseIdList(rawText, REPORT_ID_PATTERN);
    if (invalid.length > 0) {
        return `Report ids may contain letters and digits only: ${invalid[0].slice(0, 24)}`;
    }
    if (ids.length === 0) {
        return 'Enter at least one Emburse report id.';
    }
    if (ids.length > MAX_REPORT_IDS) {
        return `Enter at most ${MAX_REPORT_IDS} Emburse report ids per request.`;
    }
    return '';
}

/**
 * @param {string} rawText an optional filter box (employee ids or project keys)
 * @param {string} label name used in the message
 * @returns {string} an error message, or an empty string when the input is valid (blank is valid)
 */
export function validateFilterIds(rawText, label) {
    const { ids, invalid } = parseIdList(rawText, FILTER_ID_PATTERN);
    if (invalid.length > 0) {
        return `${label} may contain letters, digits and . _ - only: ${invalid[0].slice(0, 24)}`;
    }
    if (ids.length > MAX_REPORT_IDS) {
        return `Enter at most ${MAX_REPORT_IDS} values for ${label}.`;
    }
    return '';
}

/**
 * @param {string} status a run status
 * @returns {boolean} true when the status is final
 */
export function isTerminalStatus(status) {
    return TERMINAL_STATUSES.includes(status);
}

/**
 * Turns the Exceptions_Json__c text into datatable rows. Never throws.
 * @param {string} exceptionsJson JSON array of {lineKey, outcome, reason}
 * @returns {{id: string, lineKey: string, outcome: string, reason: string}[]} rows
 */
export function parseExceptions(exceptionsJson) {
    if (!exceptionsJson) {
        return [];
    }
    try {
        const parsed = JSON.parse(exceptionsJson);
        if (!Array.isArray(parsed)) {
            return [];
        }
        return parsed.map((item, index) => ({
            id: String(index),
            lineKey: item && item.lineKey ? String(item.lineKey) : '',
            outcome: item && item.outcome ? String(item.outcome) : '',
            reason: item && item.reason ? String(item.reason) : ''
        }));
    } catch (e) {
        return [];
    }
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
 * @param {string} days comma separated day codes
 * @returns {string[]} the valid day codes in week order
 */
export function splitDays(days) {
    const wanted = (days || '')
        .split(SEPARATORS)
        .map((token) => token.trim().toUpperCase())
        .filter((token) => DAY_CODES.includes(token));
    return DAY_CODES.filter((code) => wanted.includes(code));
}

/**
 * Business wording for a run status.
 * @param {string} status run status as stored (QUEUED, RUNNING, COMPLETED, ...)
 * @returns {string} text shown to business users
 */
export function statusLabel(status) {
    const labels = {
        QUEUED: 'Waiting to start',
        RUNNING: 'Running',
        COMPLETED: 'Completed',
        COMPLETED_WITH_ERRORS: 'Completed with issues',
        FAILED: 'Failed',
        CONFLICT: 'Not started (another import was running)',
        UNKNOWN: 'Status unknown'
    };
    return labels[status] || status || '';
}

/**
 * Turns a comma separated status list from the setting into readable text, for example "Approved, Paid".
 * @param {string} csv statuses as typed in the setting, may be blank
 * @returns {string} readable list; Approved when blank
 */
export function statusListText(csv) {
    const parts = String(csv || '')
        .split(',')
        .map((part) => part.trim())
        .filter((part) => part.length > 0);
    return parts.length > 0 ? parts.join(', ') : 'Approved';
}

/**
 * Business definitions of the numbers on the Status tab.
 * caption = one short line under the number, help = the longer explanation.
 */
export const COUNT_DEFINITIONS = [
    {
        key: 'received',
        label: 'Received',
        caption: 'Expenses Emburse sent',
        help: 'Every expense line found in the Emburse reports that were read, before any rule is applied. Received is the sum of all the other numbers.'
    },
    {
        key: 'createdCount',
        label: 'Created',
        caption: 'New in Certinia',
        help: 'New expenses written to Certinia by this import.'
    },
    {
        key: 'updatedCount',
        label: 'Updated',
        caption: 'Changed in Certinia',
        help: 'Expenses that were already in Certinia and were changed by this import.'
    },
    {
        key: 'skippedDuplicate',
        label: 'Already in Certinia',
        caption: 'Nothing to do',
        help: 'Expenses that are already in Certinia exactly as in Emburse, so nothing was written. This is what makes it safe to run the import again.'
    },
    {
        key: 'adjusted',
        label: 'Corrected',
        caption: 'Amount changed in Emburse',
        help: 'Expenses whose amount was changed in Emburse after they were imported. Certinia keeps the old line, gets a line that reverses it and a new line with the corrected amount.'
    },
    {
        key: 'excluded',
        label: 'Left out on purpose',
        caption: 'Not meant to be imported',
        help: 'Expenses skipped by a business rule, for example not yet Approved, personal expenses, or not matching the filter you entered. This is normal and needs no action.'
    },
    {
        key: 'rejected',
        label: 'Needs attention',
        caption: 'Missing data in Certinia',
        help: 'Expenses that could not be imported because something is missing or closed in Certinia, for example the employee, project, milestone, expense type or currency. Fix the data, then run the import again. The table below says what is missing.'
    },
    {
        key: 'failed',
        label: 'Failed',
        caption: 'Certinia refused the save',
        help: 'Expenses that Certinia refused when they were saved. Ask your administrator to look at the reason shown in the table below.'
    }
];

const REASON_MEANINGS = {
    NOT_APPROVED: 'Not in an imported status yet (see the status shown above).',
    PARENT_LINE: 'A summary line in Emburse; its detail lines are imported instead.',
    PERSONAL: 'Marked personal in Emburse, so it is not charged to a project.',
    ZERO_AMOUNT: 'The amount is zero.',
    INTERNAL_CARD_SPEND: 'Firm credit card spend on an internal project, left out by business rule.',
    NOT_EXPORTED: 'Emburse has not exported this expense yet.',
    EXPORT_STATUS_NOT_ELIGIBLE: 'The Emburse export status does not allow the import yet.',
    EMPLOYEE_FILTER: 'Left out by the employee filter you entered.',
    PROJECT_FILTER: 'Left out by the project filter you entered.',
    MILESTONE_FILTER: 'Left out by the milestone filter you entered.',
    FILTER_UNDECIDED: 'Held until the business decides the rule.',
    RESOURCE_NOT_FOUND: 'The employee is not a Resource in Certinia. Check the employee id.',
    RESOURCE_INACTIVE: 'The employee is an inactive Resource in Certinia.',
    SALESFORCE_USER_NOT_FOUND: 'The employee has no Salesforce user linked on the Resource, so no owner can be set.',
    SALESFORCE_USER_INACTIVE: 'The Salesforce user linked to the employee is inactive.',
    PROJECT_NOT_FOUND: 'No Certinia project has this Emburse project number.',
    PROJECT_INACTIVE: 'The Certinia project is not active.',
    PROJECT_CLOSED: 'The Certinia project is closed for expense entry.',
    MILESTONE_NOT_FOUND: 'No Certinia milestone has this Emburse milestone id.',
    MILESTONE_PROJECT_MISMATCH: 'The milestone belongs to a different project than the expense.',
    MILESTONE_CLOSED: 'The Certinia milestone is closed for expense entry.',
    ASSIGNMENT_REQUIRED_NOT_FOUND: 'The employee is not assigned to the project in Certinia.',
    TYPE_UNMAPPED: 'The Emburse expense type has no Certinia expense type yet.',
    TYPE_NOT_ALLOWED: 'The Certinia expense type it maps to is not on the allowed list.',
    BILLABLE_FLAG_MISSING: 'Emburse did not say whether this client expense is billable.',
    CURRENCY_UNSUPPORTED: 'The currency is not enabled for the import.',
    NO_PROJECT_ALLOCATION: 'The expense has no project in Emburse.',
    AMOUNT_INVALID: 'The amount in Emburse is not valid.',
    SPLIT_INVALID: 'The project split in Emburse does not add up to the expense amount.',
    DATE_INVALID: 'The expense date in Emburse is not valid.',
    REPORT_LOCKED: 'The Certinia expense report is invoiced or locked and cannot be reopened.',
    REPORT_LEFT_DRAFT: 'The expenses were added, but the report could not be set back to Approved. Approve it in Certinia.',
    REPORT_UPSERT_FAILED: 'Certinia refused to create or update the expense report.',
    UNABLE_TO_LOCK_ROW: 'Certinia was busy with the same record. Run the import again.',
    ADJUSTMENT_PARTIAL: 'Only half of an amount correction was saved. Ask an administrator to check it.',
    SKIPPED_DUPLICATE: 'Already in Certinia, unchanged.'
};

/**
 * Plain-language meaning of a reason code reported for an expense.
 * @param {string} code reason code, for example RESOURCE_NOT_FOUND
 * @returns {string} business wording; the code itself when it is not known
 */
export function reasonMeaning(code) {
    if (!code) {
        return '';
    }
    if (REASON_MEANINGS[code]) {
        return REASON_MEANINGS[code];
    }
    if (code.indexOf('CERTINIA') === 0) {
        return `Certinia refused the expense (${code}). Ask an administrator to check it.`;
    }
    return `Technical reason: ${code}.`;
}

/**
 * One sentence that tells what a run did, from its counts.
 * @param {object} run run data returned by Apex
 * @returns {string} sentence for the Status tab
 */
export function describeRun(run) {
    if (!run) {
        return '';
    }
    const value = (number) => (number === null || number === undefined ? 0 : number);
    const received = value(run.received);
    if (!isTerminalStatus(run.status)) {
        return 'The import is still running. The numbers below fill in when it finishes.';
    }
    if (received === 0) {
        return run.status === 'FAILED' || run.status === 'CONFLICT'
            ? 'The import did not run, so no expenses were read from Emburse.'
            : 'Emburse had no expenses for this import.';
    }
    const parts = [`${value(run.createdCount)} created in Certinia`];
    if (value(run.updatedCount) + value(run.adjusted) > 0) {
        parts.push(`${value(run.updatedCount) + value(run.adjusted)} corrected`);
    }
    if (value(run.skippedDuplicate) > 0) {
        parts.push(`${value(run.skippedDuplicate)} already there`);
    }
    if (value(run.excluded) > 0) {
        parts.push(`${value(run.excluded)} left out on purpose`);
    }
    if (value(run.rejected) > 0) {
        parts.push(`${value(run.rejected)} need attention`);
    }
    if (value(run.failed) > 0) {
        parts.push(`${value(run.failed)} failed`);
    }
    return `Emburse sent ${received} expenses: ${parts.join(', ')}.`;
}

/**
 * How long a run took, in plain words.
 * @param {number|null|undefined} seconds run duration in seconds (Finished minus Started)
 * @returns {string} for example "45 sec", "3 min 5 sec", "1 hr 2 min"; empty text when the run has no duration yet
 */
export function durationText(seconds) {
    if (seconds === null || seconds === undefined || Number.isNaN(Number(seconds)) || Number(seconds) < 0) {
        return '';
    }
    const total = Math.round(Number(seconds));
    const hours = Math.floor(total / 3600);
    const minutes = Math.floor((total % 3600) / 60);
    const rest = total % 60;
    if (hours > 0) {
        return minutes > 0 ? `${hours} hr ${minutes} min` : `${hours} hr`;
    }
    if (minutes > 0) {
        return rest > 0 ? `${minutes} min ${rest} sec` : `${minutes} min`;
    }
    return `${rest} sec`;
}

const TIME_ZONE_LABELS = {
    'America/New_York': 'ET (Eastern Time)',
    'America/Detroit': 'ET (Eastern Time)',
    'America/Chicago': 'CT (Central Time)',
    'America/Denver': 'MT (Mountain Time)',
    'America/Phoenix': 'MST (Arizona, no daylight saving)',
    'America/Los_Angeles': 'PT (Pacific Time)',
    'America/Anchorage': 'AKT (Alaska Time)',
    'Pacific/Honolulu': 'HST (Hawaii Time)',
    'America/Toronto': 'ET (Eastern Time)',
    'Europe/London': 'UK (London Time)',
    'Europe/Paris': 'CET (Central European Time)',
    'Europe/Berlin': 'CET (Central European Time)',
    'Asia/Kolkata': 'IST (India Standard Time)',
    'Asia/Calcutta': 'IST (India Standard Time)',
    'Asia/Singapore': 'SGT (Singapore Time)',
    'Australia/Sydney': 'AET (Sydney Time)',
    GMT: 'GMT (Greenwich Mean Time)',
    UTC: 'UTC (Coordinated Universal Time)'
};

/**
 * Friendly name of a time zone, for example America/New_York gives ET (Eastern Time).
 * @param {string} zoneId IANA time zone id
 * @returns {string} the friendly name followed by the id in brackets when known, else the id itself
 */
export function timeZoneLabel(zoneId) {
    if (!zoneId) {
        return '';
    }
    return TIME_ZONE_LABELS[zoneId] ? `${TIME_ZONE_LABELS[zoneId]} - ${zoneId}` : zoneId;
}

/**
 * Short name only, for example ET (Eastern Time) without the id.
 * @param {string} zoneId IANA time zone id
 * @returns {string} the friendly name or the id
 */
export function timeZoneShortLabel(zoneId) {
    return TIME_ZONE_LABELS[zoneId] || zoneId || '';
}

/**
 * Hour, minute and weekday of an instant as seen in a time zone.
 * @param {string|Date} instant ISO string or Date
 * @param {string} zoneId IANA time zone id
 * @returns {{hour: number, minute: number, day: string}|null} day is SUN..SAT; null when the input is not usable
 */
export function zonedParts(instant, zoneId) {
    const date = instant instanceof Date ? instant : new Date(instant);
    if (!instant || Number.isNaN(date.getTime())) {
        return null;
    }
    try {
        const parts = new Intl.DateTimeFormat('en-US', {
            timeZone: zoneId,
            hourCycle: 'h23',
            hour: '2-digit',
            minute: '2-digit',
            weekday: 'short'
        }).formatToParts(date);
        const pick = (type) => parts.find((part) => part.type === type).value;
        return { hour: Number(pick('hour')), minute: Number(pick('minute')), day: pick('weekday').toUpperCase().slice(0, 3) };
    } catch (e) {
        return null;
    }
}

/**
 * Moves day codes forward or backward by whole days (used when a time crosses midnight between two time zones).
 * @param {string[]} codes day codes
 * @param {number} delta days to move, may be negative
 * @returns {string[]} the moved codes in week order
 */
export function shiftDays(codes, delta) {
    if (!delta) {
        return DAY_CODES.filter((code) => codes.includes(code));
    }
    const moved = codes.map((code) => DAY_CODES[(DAY_CODES.indexOf(code) + delta + 7 * 2) % 7]);
    return DAY_CODES.filter((code) => moved.includes(code));
}

/**
 * Plain wording for a set of days.
 * @param {string[]} codes day codes
 * @returns {string} Every day, Weekdays (Mon to Fri) or a list such as Mon, Wed, Fri
 */
export function describeDays(codes) {
    const days = DAY_CODES.filter((code) => (codes || []).includes(code));
    if (days.length === 0 || days.length === 7) {
        return 'Every day';
    }
    if (days.join(',') === 'MON,TUE,WED,THU,FRI') {
        return 'Weekdays (Mon to Fri)';
    }
    return days.map((code) => code.charAt(0) + code.slice(1).toLowerCase()).join(', ');
}

/**
 * @param {number} hour 0 to 23
 * @param {number} minute 0 to 59
 * @returns {string} for example 10:00 AM
 */
export function formatClock(hour, minute) {
    const h = Number(hour) || 0;
    const m = Number(minute) || 0;
    const suffix = h >= 12 ? 'PM' : 'AM';
    const twelve = h % 12 === 0 ? 12 : h % 12;
    return `${twelve}:${String(m).padStart(2, '0')} ${suffix}`;
}

/**
 * How far one time zone is ahead of another at a given moment (daylight saving included).
 * @param {string} fromZone IANA id of the reference zone
 * @param {string} toZone IANA id of the zone compared with it
 * @param {Date} [at] the moment, now by default
 * @returns {number|null} minutes toZone is ahead of fromZone (negative when behind); null when a zone is unusable
 */
export function minutesAhead(fromZone, toZone, at = new Date()) {
    const wallClock = (zone) => {
        const parts = new Intl.DateTimeFormat('en-US', {
            timeZone: zone,
            hourCycle: 'h23',
            year: 'numeric',
            month: 'numeric',
            day: 'numeric',
            hour: 'numeric',
            minute: 'numeric'
        }).formatToParts(at);
        const pick = (type) => Number(parts.find((part) => part.type === type).value);
        return Date.UTC(pick('year'), pick('month') - 1, pick('day'), pick('hour'), pick('minute'));
    };
    try {
        return Math.round((wallClock(toZone) - wallClock(fromZone)) / 60000);
    } catch (e) {
        return null;
    }
}

/**
 * Plain wording for a gap in minutes, for example 2 hours or 5 hours 30 minutes.
 * @param {number} minutes absolute gap
 * @returns {string} the wording
 */
export function describeGap(minutes) {
    const total = Math.abs(minutes);
    const hours = Math.floor(total / 60);
    const rest = total % 60;
    const hourText = `${hours} hour${hours === 1 ? '' : 's'}`;
    if (rest === 0) {
        return hourText;
    }
    return hours === 0 ? `${rest} minutes` : `${hourText} ${rest} minutes`;
}
