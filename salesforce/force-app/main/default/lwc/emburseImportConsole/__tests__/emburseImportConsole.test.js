// Jest tests of the console states. Written locally; NOT executed (no Jest setup exists in this folder yet).
// Needs @salesforce/sfdx-lwc-jest. Apex imports and lightning/confirm are mocked virtually.
import { createElement } from 'lwc';
import EmburseImportConsole from 'c/emburseImportConsole';
import { CurrentPageReference } from 'lightning/navigation';
import LightningConfirm from 'lightning/confirm';
import getSettings from '@salesforce/apex/EmburseImportController.getSettings';
import startStandardRun from '@salesforce/apex/EmburseImportController.startStandardRun';
import startRunByReportIds from '@salesforce/apex/EmburseImportController.startRunByReportIds';
import getRun from '@salesforce/apex/EmburseImportController.getRun';
import getHistory from '@salesforce/apex/EmburseImportController.getHistory';
import rescheduleJob from '@salesforce/apex/EmburseImportController.rescheduleJob';
import { getRecord } from 'lightning/uiRecordApi';

jest.mock('@salesforce/apex/EmburseImportController.getSettings', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseImportController.startStandardRun', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseImportController.startRunByReportIds', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseImportController.getRun', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseImportController.getHistory', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseImportController.rescheduleJob', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('lightning/confirm', () => ({ __esModule: true, default: { open: jest.fn() } }), { virtual: true });

const SETTINGS = {
    enabled: true,
    startHour: 10,
    startMinute: 0,
    daysOfWeek: 'MON,TUE',
    defaultDryRun: true,
    lookbackDays: 90,
    maxReportIds: 20,
    isAdmin: false,
    isSandbox: true,
    jobScheduled: false,
    userTimeZone: 'America/New_York',
    showDryRun: false,
    manualLineStatuses: 'Approved',
    scheduledLineStatuses: 'Approved'
};

const QUEUED_RUN = {
    recordId: 'a00000000000001AAA',
    name: 'EIR-00001',
    status: 'QUEUED',
    dryRun: false,
    triggerType: 'MANUAL_STANDARD',
    isTerminal: false
};

const FINAL_RUN = {
    ...QUEUED_RUN,
    status: 'COMPLETED_WITH_ERRORS',
    isTerminal: true,
    received: 10,
    rejected: 2,
    exceptionsJson:
        '[{"lineKey":"L1-1","outcome":"REJECTED","reason":"NO_RESOURCE"},{"lineKey":"L2-1","outcome":"FAILED","reason":"WRITE_ERROR"}]'
};

const flushPromises = async () => {
    for (let i = 0; i < 6; i++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
};

function mount() {
    const element = createElement('c-emburse-import-console', { is: EmburseImportConsole });
    document.body.appendChild(element);
    return element;
}

const byDataId = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

describe('c-emburse-import-console', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows the environment badge and hides the Admin tab for an operator', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'environment').label).toBe('Sandbox');
        expect(element.shadowRoot.querySelector('lightning-tab[value="admin"]')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-tab[value="byReport"]')).not.toBeNull();
    });

    it('shows the Admin tab for an administrator and labels production', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true, isSandbox: false });
        const element = mount();
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-tab[value="admin"]')).not.toBeNull();
        expect(byDataId(element, 'environment').label).toBe('Production');
    });

    it('shows an access message and no tabs when Apex refuses the user', async () => {
        getSettings.mockRejectedValue({ body: { message: 'You do not have permission to use the Emburse import.' } });
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'access-error').textContent).toContain('permission');
        expect(element.shadowRoot.querySelector('lightning-tabset')).toBeNull();
    });

    it('does not start a run when the confirmation is cancelled', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        LightningConfirm.open.mockResolvedValue(false);
        const element = mount();
        await flushPromises();

        byDataId(element, 'run-import').click();
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(startStandardRun).not.toHaveBeenCalled();
    });

    it('starts a real run after confirmation and moves to the Status tab', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        LightningConfirm.open.mockResolvedValue(true);
        startStandardRun.mockResolvedValue(QUEUED_RUN);
        const element = mount();
        await flushPromises();

        byDataId(element, 'run-import').click();
        await flushPromises();

        expect(startStandardRun).toHaveBeenCalledWith({ dryRun: false });
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('status');
        expect(byDataId(element, 'run-status').label).toBe('QUEUED');
        expect(byDataId(element, 'polling-note')).not.toBeNull();
    });

    it('tells the user on the Run now tab that an import takes a few minutes', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'run-wait-note').textContent).toContain('few minutes');
    });

    it('hides the Dry run controls while the setting Show Dry Run is off', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'dry-run')).toBeNull();
        expect(byDataId(element, 'byReportDryRun')).toBeNull();
        expect(byDataId(element, 'run-import')).not.toBeNull();
    });

    it('names the configured statuses in the criteria and the intro text', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, manualLineStatuses: 'Approved, Paid' });
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'lookback-text').textContent).toContain('Approved, Paid');
        expect(byDataId(element, 'criteria').textContent).toContain('Approved, Paid');
        expect(byDataId(element, 'criteria').textContent).not.toContain('Mule');
    });

    it('shows the last import with its tiles on the Run now tab', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        getHistory.mockResolvedValue([{ ...FINAL_RUN, createdCount: 7, failed: 1, durationSeconds: 64, startedAt: '2026-11-26T10:00:00.000Z' }]);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'last-run-name').textContent).toBe('EIR-00001');
        expect(byDataId(element, 'last-run-status').textContent).toBe('Completed with issues');
        expect(byDataId(element, 'last-run-duration').textContent).toContain('1 min 4 sec');
        expect(byDataId(element, 'no-last-run')).toBeNull();
    });

    it('says so when no import has been started yet', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        getHistory.mockResolvedValue([]);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'no-last-run')).not.toBeNull();
    });

    it('calls the scheduler tab Import Scheduler', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true });
        const element = mount();
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-tab[value="admin"]').label).toBe('Import Scheduler');
        expect(byDataId(element, 'scheduled-statuses').textContent).toContain('Approved');
    });

    it('starts a dry run with dryRun true when the setting shows the button', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, showDryRun: true });
        LightningConfirm.open.mockResolvedValue(true);
        startStandardRun.mockResolvedValue({ ...QUEUED_RUN, dryRun: true });
        const element = mount();
        await flushPromises();

        byDataId(element, 'dry-run').click();
        await flushPromises();

        expect(startStandardRun).toHaveBeenCalledWith({ dryRun: true });
    });

    it('raises an error toast and stays on the tab when Apex refuses the run', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        LightningConfirm.open.mockResolvedValue(true);
        startStandardRun.mockRejectedValue({ body: { message: 'A run is already in progress.' } });
        const element = mount();
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);
        await flushPromises();

        byDataId(element, 'run-import').click();
        await flushPromises();

        expect(toastHandler).toHaveBeenCalledTimes(1);
        expect(toastHandler.mock.calls[0][0].detail.variant).toBe('error');
        expect(toastHandler.mock.calls[0][0].detail.message).toBe('A run is already in progress.');
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('run');
    });

    it('disables the run buttons while another run is active', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, showDryRun: true, activeRunRecordId: 'a00000000000009AAA' });
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'run-import').disabled).toBe(true);
        expect(byDataId(element, 'dry-run').disabled).toBe(true);
        expect(byDataId(element, 'active-run-note')).not.toBeNull();
    });

    it('does not call Apex for invalid report ids', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        const textarea = byDataId(element, 'reportIds');
        textarea.value = 'PR-1';
        textarea.dispatchEvent(new CustomEvent('change'));
        byDataId(element, 'import-by-report').click();
        await flushPromises();

        expect(LightningConfirm.open).not.toHaveBeenCalled();
        expect(startRunByReportIds).not.toHaveBeenCalled();
    });

    it('sends normalized input of the by-report form after confirmation', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        LightningConfirm.open.mockResolvedValue(true);
        startRunByReportIds.mockResolvedValue({ ...QUEUED_RUN, triggerType: 'MANUAL_BY_REPORT', dryRun: true });
        const element = mount();
        await flushPromises();

        const textarea = byDataId(element, 'reportIds');
        textarea.value = 'pr0053897312\nab12';
        textarea.dispatchEvent(new CustomEvent('change'));
        byDataId(element, 'import-by-report').click();
        await flushPromises();

        expect(startRunByReportIds).toHaveBeenCalledWith({
            reportIdsText: 'pr0053897312\nab12',
            employeeIds: '',
            projectKeys: '',
            milestoneKeys: '',
            dryRun: false
        });
    });

    it('explains the numbers of a finished run in business words', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        getRun.mockResolvedValue({ ...FINAL_RUN, createdCount: 7, failed: 1, excluded: 0 });
        getHistory.mockResolvedValue([FINAL_RUN]);
        const element = mount();
        await flushPromises();

        const historyTab = element.shadowRoot.querySelector('lightning-tab[value="history"]');
        historyTab.dispatchEvent(new CustomEvent('active'));
        await flushPromises();
        byDataId(element, 'history-table').dispatchEvent(
            new CustomEvent('rowaction', { detail: { action: { name: 'view' }, row: FINAL_RUN } })
        );
        await flushPromises();

        expect(byDataId(element, 'run-summary').textContent).toContain('Emburse sent 10 expenses');
        expect(element.shadowRoot.querySelectorAll('[data-id="count-tiles"] lightning-helptext')).toHaveLength(8);
        expect(byDataId(element, 'count-help')).not.toBeNull();
        expect(byDataId(element, 'exceptions-table').data[0].meaning).toBeTruthy();
    });

    it('shows counts and the parsed exceptions of a finished run opened from the history', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        getHistory.mockResolvedValue([FINAL_RUN]);
        getRun.mockResolvedValue(FINAL_RUN);
        const element = mount();
        await flushPromises();

        const historyTab = element.shadowRoot.querySelector('lightning-tab[value="history"]');
        historyTab.dispatchEvent(new CustomEvent('active'));
        await flushPromises();
        const table = byDataId(element, 'history-table');
        table.dispatchEvent(new CustomEvent('rowaction', { detail: { action: { name: 'view' }, row: FINAL_RUN } }));
        await flushPromises();

        expect(getRun).toHaveBeenCalledWith({ recordId: FINAL_RUN.recordId });
        expect(byDataId(element, 'run-status').label).toBe('COMPLETED_WITH_ERRORS');
        expect(byDataId(element, 'exceptions-table').data).toHaveLength(2);
        expect(byDataId(element, 'exceptions-table').data[0].reason).toBe('NO_RESOURCE');
        expect(byDataId(element, 'polling-note')).toBeNull();
    });

    it('highlights the time zone of the current user on the scheduler tab', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true, userTimeZone: 'Asia/Kolkata' });
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'tz-name').textContent).toBe('IST (India Standard Time) - Asia/Kolkata');
        expect(byDataId(element, 'tz-note').textContent).toContain('ET (Eastern Time)');
        expect(byDataId(element, 'adminTime').label).toBe('Start time (IST (India Standard Time))');
    });

    it('shows the days of the week in one group of day buttons', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true });
        const element = mount();
        await flushPromises();

        const days = element.shadowRoot.querySelectorAll('[data-id="adminDays"] lightning-input');
        expect(days).toHaveLength(7);
        expect(days[0].checked).toBe(true);
        expect(days[1].checked).toBe(true);
        expect(days[2].checked).toBe(false);
    });

    it('shows the name of each day under its button', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true });
        const element = mount();
        await flushPromises();

        const labels = Array.from(element.shadowRoot.querySelectorAll('[data-id="day-label"]')).map((node) => node.textContent);
        expect(labels).toEqual(['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']);
    });

    it('shows the report owner filter, and no project or milestone filter, on Import by Report Id', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'projectKeys')).toBeNull();
        expect(byDataId(element, 'reportOwner')).not.toBeNull();
        expect(byDataId(element, 'employeeIds')).toBeNull();
        // CRTN-234/245 2026-11-27: milestone filter hidden until the client confirms it
        expect(byDataId(element, 'milestoneKeys')).toBeNull();
    });

    it('keeps Import reports disabled until one filter has input', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'import-by-report').disabled).toBe(true);

        const textarea = byDataId(element, 'reportIds');
        textarea.value = 'PR0053897312';
        textarea.dispatchEvent(new CustomEvent('change'));
        await flushPromises();

        expect(byDataId(element, 'import-by-report').disabled).toBe(false);
    });

    // Skipped while SHOW_MILESTONE_FILTER is false (milestone filter hidden, CRTN-234/245 2026-11-27). Re-enable with the flag.
    it.skip('enables Import reports for a milestone id alone, and the hint explains the rule until then', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        expect(byDataId(element, 'by-report-hint')).not.toBeNull();
        const milestones = byDataId(element, 'milestoneKeys');
        milestones.value = '65556_1';
        milestones.dispatchEvent(new CustomEvent('change'));
        await flushPromises();

        expect(byDataId(element, 'import-by-report').disabled).toBe(false);
        expect(byDataId(element, 'by-report-hint')).toBeNull();
    });

    // Skipped while SHOW_MILESTONE_FILTER is false. Re-enable with the flag.
    it.skip('shows a milestone error and does not call Apex when the milestone id is invalid', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        LightningConfirm.open.mockResolvedValue(true);
        const element = mount();
        await flushPromises();

        const milestones = byDataId(element, 'milestoneKeys');
        milestones.value = 'bad id!';
        milestones.dispatchEvent(new CustomEvent('change'));
        byDataId(element, 'import-by-report').click();
        await flushPromises();

        expect(LightningConfirm.open).not.toHaveBeenCalled();
        expect(startRunByReportIds).not.toHaveBeenCalled();
    });

    it('sends the employee id of the chosen report owner as the employee filter', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        LightningConfirm.open.mockResolvedValue(true);
        startRunByReportIds.mockResolvedValue({ ...QUEUED_RUN, triggerType: 'MANUAL_STANDARD', dryRun: false });
        const element = mount();
        await flushPromises();

        const owner = byDataId(element, 'reportOwner');
        owner.dispatchEvent(new CustomEvent('change', { detail: { recordId: '003000000000001AAA' } }));
        await flushPromises();
        getRecord.emit({ fields: { Employee_ID__c: { value: '201016' } } });
        await flushPromises();

        expect(byDataId(element, 'import-by-report').disabled).toBe(false);
        byDataId(element, 'import-by-report').click();
        await flushPromises();

        expect(startRunByReportIds).toHaveBeenCalledWith({
            reportIdsText: '',
            employeeIds: '201016',
            projectKeys: '',
            milestoneKeys: '',
            dryRun: false
        });
    });

    it('refuses a report owner without an Employee ID', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();

        byDataId(element, 'reportOwner').dispatchEvent(new CustomEvent('change', { detail: { recordId: '003000000000002AAA' } }));
        await flushPromises();
        getRecord.emit({ fields: {} });
        await flushPromises();

        expect(byDataId(element, 'ownerError')).not.toBeNull();
        expect(byDataId(element, 'import-by-report').disabled).toBe(true);
    });

    it('sends a clock time and toggled days to rescheduleJob', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true });
        rescheduleJob.mockResolvedValue({ ...SETTINGS, isAdmin: true, jobScheduled: true });
        const element = mount();
        await flushPromises();

        const time = byDataId(element, 'adminTime');
        time.value = '14:30:00.000';
        time.dispatchEvent(new CustomEvent('change'));
        byDataId(element, 'days-weekdays').click();
        await flushPromises();
        byDataId(element, 'reschedule').click();
        await flushPromises();

        expect(rescheduleJob).toHaveBeenCalledWith({ hour: 14, minute: 30, days: 'MON,TUE,WED,THU,FRI', enabled: true });
    });

    it('sends the Admin tab values to rescheduleJob', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true });
        rescheduleJob.mockResolvedValue({ ...SETTINGS, isAdmin: true, jobScheduled: true });
        const element = mount();
        await flushPromises();

        byDataId(element, 'reschedule').click();
        await flushPromises();

        expect(rescheduleJob).toHaveBeenCalledWith({ hour: 10, minute: 0, days: 'MON,TUE', enabled: true });
    });
    it('opens the Status tab when the link says c__tab=status', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        getRun.mockResolvedValue({ recordId: 'a01000000000001AAA', name: 'EIR-00001', status: 'QUEUED', isTerminal: false });
        const element = mount();
        await flushPromises();

        CurrentPageReference.emit({ type: 'standard__navItemPage', attributes: {}, state: { c__tab: 'status' } });
        await flushPromises();

        expect(getRun).toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('status');
    });
});
