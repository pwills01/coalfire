// Jest tests of the Allocation Sync console states. Run with npx sfdx-lwc-jest from salesforce/.
// Needs @salesforce/sfdx-lwc-jest. Apex imports, lightning/confirm, the permission module and the schema import are mocked;
// getMilestones is a wire adapter (createApexTestWireAdapter), so tests feed it with getMilestones.emit(...).
// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
import { createElement } from 'lwc';
import EmburseProjectSyncConsole from 'c/emburseProjectSyncConsole';
import { CurrentPageReference } from 'lightning/navigation';
import LightningConfirm from 'lightning/confirm';
import getSettings from '@salesforce/apex/EmburseProjectSyncController.getSettings';
import getMilestones from '@salesforce/apex/EmburseProjectSyncController.getMilestones';
import startSyncForMilestones from '@salesforce/apex/EmburseProjectSyncController.startSyncForMilestones';
import retryRun from '@salesforce/apex/EmburseProjectSyncController.retryRun';
import retryMilestones from '@salesforce/apex/EmburseProjectSyncController.retryMilestones';
import getRun from '@salesforce/apex/EmburseProjectSyncController.getRun';
import getHistory from '@salesforce/apex/EmburseProjectSyncController.getHistory';
import getRunItems from '@salesforce/apex/EmburseProjectSyncController.getRunItems';

const mockPermissions = { run: true, admin: false };

jest.mock('@salesforce/apex/EmburseProjectSyncController.getSettings', () => ({ default: jest.fn() }), { virtual: true });
jest.mock(
    '@salesforce/apex/EmburseProjectSyncController.getMilestones',
    () => {
        const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
        return { default: createApexTestWireAdapter(jest.fn()) };
    },
    { virtual: true }
);
jest.mock('@salesforce/apex/EmburseProjectSyncController.startSyncForMilestones', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseProjectSyncController.retryRun', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseProjectSyncController.retryMilestones', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseProjectSyncController.getRun', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseProjectSyncController.getHistory', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseProjectSyncController.getRunItems', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex', () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock(
    '@salesforce/schema/pse__Milestone__c.pse__Status__c',
    () => ({ __esModule: true, default: { fieldApiName: 'pse__Status__c', objectApiName: 'pse__Milestone__c' } }),
    { virtual: true }
);
jest.mock('lightning/confirm', () => ({ __esModule: true, default: { open: jest.fn() } }), { virtual: true });
jest.mock('../emburseProjectSyncAccess', () => ({
    canRunProjectSync: () => mockPermissions.run,
    canAdminProjectSync: () => mockPermissions.admin
}));

const SETTINGS = {
    enabled: true,
    maxMilestones: 200,
    isAdmin: false,
    isSandbox: true,
    jobScheduled: true,
    nextFireTime: '2026-12-09T10:00:00.000Z',
    scheduleText: 'Every day at 5:00 AM ET',
    activeRunRecordId: null,
    notifyEmail: null
};

const ROW_1 = { milestoneId: 'm1', name: 'Alpha Revenue Milestone', customerName: 'Customer A', milestoneStatus: 'Open', closedForExpense: false, syncStatus: 'Not Synced', canSync: true };
// The Apex controller no longer blocks rows; the helpers still honour canSync=false, which this row exercises.
const ROW_2 = { milestoneId: 'm2', name: 'Beta Revenue Milestone', customerName: 'Customer A', milestoneStatus: 'Open', closedForExpense: false, syncStatus: 'Not Synced', canSync: false, blockReason: 'Blocked for the test' };
const ROW_3 = { milestoneId: 'm3', name: 'Gamma Revenue Milestone', customerName: 'Customer B', milestoneStatus: 'Open', closedForExpense: false, syncStatus: 'Failed', syncMessage: 'Emburse said no', canSync: true };
const ROW_4 = { milestoneId: 'm4', name: 'Delta Revenue Milestone', customerName: 'Customer B', milestoneStatus: 'Open', closedForExpense: false, syncStatus: 'Not Synced', canSync: true };
const PAGE = { rows: [ROW_1, ROW_2, ROW_3], total: 3, pageNumber: 1, pageSize: 50 };

const QUEUED_RUN = { recordId: 'a02000000000001AAA', name: 'EPSR-00001', status: 'QUEUED', dryRun: false, triggerType: 'MANUAL', isTerminal: false, retryableCount: 0 };
const FINAL_RUN = {
    ...QUEUED_RUN,
    status: 'COMPLETED_WITH_ERRORS',
    isTerminal: true,
    received: 3,
    sentCount: 1,
    heldCount: 1,
    failedCount: 1,
    retryableCount: 2,
    durationSeconds: 75
};
const ITEMS = [
    { itemId: 'i1', milestoneId: 'm1', milestoneName: 'Alpha Revenue Milestone', outcome: 'FAILED', reason: 'Emburse said no', retryClass: 'RETRYABLE', retryCount: 0 },
    { itemId: 'i2', milestoneId: 'm2', milestoneName: 'Beta Revenue Milestone', outcome: 'HELD', reason: 'CLIENT_MISSING', retryClass: 'DATA_FIX', retryCount: 0 },
    { itemId: 'i3', milestoneId: 'm3', milestoneName: 'Gamma Revenue Milestone', outcome: 'HELD', reason: 'REOPEN_NOT_CONFIRMED', retryClass: 'BLOCKED', retryCount: 0 }
];

const flushPromises = async () => {
    for (let i = 0; i < 10; i++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
};

const byId = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

function mount() {
    const element = createElement('c-emburse-project-sync-console', { is: EmburseProjectSyncConsole });
    document.body.appendChild(element);
    return element;
}

async function mountReady(settings = SETTINGS, page = PAGE) {
    getSettings.mockResolvedValue(settings);
    const element = mount();
    await flushPromises();
    getMilestones.emit(page);
    await flushPromises();
    return element;
}

function mountWithPermissions(run, admin) {
    mockPermissions.run = run;
    mockPermissions.admin = admin;
    return mount();
}

function setChecked(element, id, checked) {
    const input = byId(element, id);
    input.checked = checked;
    input.dispatchEvent(new CustomEvent('change'));
}

// lightning-tab receives value as a property, not as an attribute, so a [value="..."] selector finds nothing.
function findTab(element, value) {
    return Array.from(element.shadowRoot.querySelectorAll('lightning-tab')).find((tab) => tab.value === value);
}

function activateTab(element, value) {
    findTab(element, value).dispatchEvent(new CustomEvent('active'));
}

async function openRunViaLink(element, run, items) {
    getRun.mockResolvedValue(run);
    getRunItems.mockResolvedValue(items);
    CurrentPageReference.emit({ state: { c__syncRun: run.recordId } });
    await flushPromises();
}

describe('c-emburse-project-sync-console', () => {
    beforeEach(() => {
        mockPermissions.run = true;
        mockPermissions.admin = false;
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.useRealTimers();
        jest.clearAllMocks();
    });

    // ------------------------------------------------------------ permissions and access
    it('shows an access message and calls no Apex for a user without an Allocation Sync permission', async () => {
        const element = mountWithPermissions(false, false);
        await flushPromises();

        expect(byId(element, 'access-error').textContent).toContain('permission');
        expect(element.shadowRoot.querySelector('lightning-tabset')).toBeNull();
        expect(getSettings).not.toHaveBeenCalled();
    });

    it('lets an administrator with only the admin permission in', async () => {
        getSettings.mockResolvedValue({ ...SETTINGS, isAdmin: true });
        const element = mountWithPermissions(false, true);
        await flushPromises();

        expect(getSettings).toHaveBeenCalledTimes(1);
        expect(element.shadowRoot.querySelector('lightning-tabset')).not.toBeNull();
    });

    it('shows the access message when Apex refuses the user', async () => {
        getSettings.mockRejectedValue({ body: { message: 'You do not have permission to use Allocation Sync.' } });
        const element = mount();
        await flushPromises();

        expect(byId(element, 'access-error').textContent).toContain('permission');
        expect(element.shadowRoot.querySelector('lightning-tabset')).toBeNull();
    });

    it('shows the three tabs and no note about the daily job', async () => {
        const element = await mountReady();

        ['select', 'status', 'history'].forEach((value) => expect(findTab(element, value)).toBeDefined());
        expect(byId(element, 'daily-job')).toBeNull();
        // The daily job is backend only: nothing in the console schedules it.
        expect(findTab(element, 'admin')).toBeUndefined();
        expect(element.shadowRoot.querySelectorAll('lightning-tab')).toHaveLength(3);
    });

    // ------------------------------------------------------------ milestone list and selection
    it('lists the milestones and disables the ones that cannot be synced', async () => {
        const element = await mountReady();

        expect(byId(element, 'm1').disabled).toBe(false);
        expect(byId(element, 'm2').disabled).toBe(true);
        expect(byId(element, 'm3').disabled).toBe(false);
        expect(byId(element, 'milestone-table').textContent).toContain('Blocked for the test');
        expect(byId(element, 'milestone-table').textContent).toContain('Emburse said no');
        expect(byId(element, 'total-count').textContent).toContain('3 milestones');
    });

    it('shows a message when no milestone matches', async () => {
        const element = await mountReady(SETTINGS, { rows: [], total: 0, pageNumber: 1, pageSize: 50 });

        expect(byId(element, 'no-milestones')).not.toBeNull();
        expect(byId(element, 'milestone-table')).toBeNull();
    });

    it('selects a row and keeps Sync disabled until something is selected', async () => {
        const element = await mountReady();
        expect(byId(element, 'sync-selected').disabled).toBe(true);

        setChecked(element, 'm1', true);
        await flushPromises();

        expect(byId(element, 'selection-count').textContent).toContain('1 selected');
        expect(byId(element, 'sync-selected').disabled).toBe(false);
        expect(byId(element, 'clear-selection').disabled).toBe(false);
    });

    it('selects only the rows that can be synced with Select all on the page', async () => {
        const element = await mountReady();

        setChecked(element, 'select-page', true);
        await flushPromises();

        expect(byId(element, 'selection-count').textContent).toContain('2 selected');
        expect(byId(element, 'm1').checked).toBe(true);
        expect(byId(element, 'm2').checked).toBe(false);
        expect(byId(element, 'm3').checked).toBe(true);
    });

    it('never selects more than the allowed number and tells the user', async () => {
        const element = await mountReady({ ...SETTINGS, maxMilestones: 1 });

        setChecked(element, 'select-page', true);
        await flushPromises();

        expect(byId(element, 'selection-count').textContent).toContain('1 selected');
        expect(byId(element, 'selection-note').textContent).toContain('at most 1');
    });

    it('clears the selection', async () => {
        const element = await mountReady();
        setChecked(element, 'm1', true);
        await flushPromises();

        byId(element, 'clear-selection').click();
        await flushPromises();

        expect(byId(element, 'selection-count').textContent).toContain('0 selected');
        expect(byId(element, 'sync-selected').disabled).toBe(true);
    });

    // ------------------------------------------------------------ infinite scroll
    function scrollToEnd(element) {
        const scroller = byId(element, 'milestone-scroll');
        Object.defineProperty(scroller, 'scrollHeight', { value: 1000, configurable: true });
        Object.defineProperty(scroller, 'clientHeight', { value: 400, configurable: true });
        Object.defineProperty(scroller, 'scrollTop', { value: 590, configurable: true, writable: true });
        scroller.dispatchEvent(new CustomEvent('scroll'));
    }

    it('has no Previous and Next buttons', async () => {
        const element = await mountReady(SETTINGS, { ...PAGE, total: 120 });

        expect(byId(element, 'previous-page')).toBeNull();
        expect(byId(element, 'next-page')).toBeNull();
        expect(byId(element, 'page-text')).toBeNull();
    });

    it('loads the next page when the list is scrolled to its end and keeps the rows already shown', async () => {
        const element = await mountReady(SETTINGS, { ...PAGE, total: 4 });

        scrollToEnd(element);
        await flushPromises();
        if (typeof getMilestones.getLastConfig === 'function') {
            expect(getMilestones.getLastConfig().pageNumber).toBe(2);
        }
        getMilestones.emit({ rows: [ROW_4], total: 4, pageNumber: 2, pageSize: 50 });
        await flushPromises();

        expect(byId(element, 'm1')).not.toBeNull();
        expect(byId(element, 'm4')).not.toBeNull();
        expect(byId(element, 'loading-more')).toBeNull();
    });

    it('does not load another page when every milestone is already shown', async () => {
        const element = await mountReady();

        scrollToEnd(element);
        await flushPromises();

        if (typeof getMilestones.getLastConfig === 'function') {
            expect(getMilestones.getLastConfig().pageNumber).toBe(1);
        }
        expect(byId(element, 'loading-more')).toBeNull();
    });

    it('sends the filters to the milestone query and goes back to page 1', async () => {
        const element = await mountReady(SETTINGS, { ...PAGE, total: 120 });
        scrollToEnd(element);
        await flushPromises();

        byId(element, 'sync-filter').dispatchEvent(new CustomEvent('change', { detail: { value: 'FAILED' } }));
        await flushPromises();

        if (typeof getMilestones.getLastConfig === 'function') {
            expect(getMilestones.getLastConfig().syncFilter).toBe('FAILED');
            expect(getMilestones.getLastConfig().pageNumber).toBe(1);
        }
    });

    it('applies the search text on Enter and on the Search button', async () => {
        const element = await mountReady();
        const search = byId(element, 'search');
        search.value = 'Customer A';
        search.dispatchEvent(new CustomEvent('change'));
        const enter = new CustomEvent('keyup');
        enter.key = 'Enter';
        search.dispatchEvent(enter);
        await flushPromises();

        if (typeof getMilestones.getLastConfig === 'function') {
            expect(getMilestones.getLastConfig().searchTerm).toBe('Customer A');
        }
        expect(byId(element, 'search-button')).not.toBeNull();
    });

    it('shows the list error when the query is refused', async () => {
        getSettings.mockResolvedValue(SETTINGS);
        const element = mount();
        await flushPromises();
        // The Apex test adapter wraps what it is given as error.body, like a real Apex error.
        getMilestones.error({ message: 'Query failed' });
        await flushPromises();

        expect(byId(element, 'list-error').textContent).toContain('Query failed');
    });

    // ------------------------------------------------------------ start sync
    it('does not start a sync when the confirmation is cancelled', async () => {
        LightningConfirm.open.mockResolvedValue(false);
        const element = await mountReady();
        setChecked(element, 'm1', true);
        await flushPromises();

        byId(element, 'sync-selected').click();
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(startSyncForMilestones).not.toHaveBeenCalled();
    });

    it('has no dry run option and explains what the sync does in the background', async () => {
        const element = await mountReady({ ...SETTINGS, isAdmin: true });

        expect(byId(element, 'dry-run')).toBeNull();
        expect(byId(element, 'dry-run-wrapper')).toBeNull();
        expect(byId(element, 'dry-run-banner')).toBeNull();
        const text = byId(element, 'process-text').textContent;
        expect(text).toContain('Only revenue milestones are synced');
        expect(text).toContain('approver and the people on its assignments');
        expect(text).toContain('created first');
        expect(byId(element, 'sync-selected').label).toBe('Sync selected to Emburse');
    });

    it('uses allocation wording: no Project or Allocation key columns and no key warning', async () => {
        const element = await mountReady();

        const headers = Array.from(element.shadowRoot.querySelectorAll('th[scope="col"]')).map((th) => th.textContent.trim());
        expect(headers).toEqual(expect.arrayContaining(['Milestone', 'Milestone status', 'Customer', 'Sync status', 'Last synced', 'Note']));
        expect(headers).not.toContain('Project');
        expect(headers).not.toContain('Allocation key');
        expect(headers).not.toContain('Client number');
        expect(byId(element, 'milestone-table').textContent).toContain('Customer A');
        expect(byId(element, 'milestone-table').textContent).not.toContain('Allocation key is missing');
        expect(byId(element, 'search').label).toBe('Search milestones or customers');
    });

    it('starts the sync for the selected milestones without a dry run argument and moves to the Status tab', async () => {
        LightningConfirm.open.mockResolvedValue(true);
        startSyncForMilestones.mockResolvedValue(QUEUED_RUN);
        const element = await mountReady();
        setChecked(element, 'm1', true);
        setChecked(element, 'm3', true);
        await flushPromises();

        byId(element, 'sync-selected').click();
        await flushPromises();

        expect(LightningConfirm.open.mock.calls[0][0].message.toLowerCase()).not.toContain('dry run');
        expect(startSyncForMilestones).toHaveBeenCalledWith({ milestoneIds: ['m1', 'm3'] });
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('status');
        expect(byId(element, 'run-name').textContent).toBe('EPSR-00001');
        expect(byId(element, 'polling-note')).not.toBeNull();
    });

    it('keeps the user on the list and shows a sticky error toast when Apex refuses the sync', async () => {
        LightningConfirm.open.mockResolvedValue(true);
        startSyncForMilestones.mockRejectedValue({ body: { message: 'A sync is already running.' } });
        const element = await mountReady();
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);
        setChecked(element, 'm1', true);
        await flushPromises();

        byId(element, 'sync-selected').click();
        await flushPromises();

        const detail = toastHandler.mock.calls[0][0].detail;
        expect(detail.variant).toBe('error');
        expect(detail.message).toBe('A sync is already running.');
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('select');
    });

    it('blocks a second sync while one is running and can open the running one', async () => {
        getRun.mockResolvedValue(QUEUED_RUN);
        const element = await mountReady({ ...SETTINGS, activeRunRecordId: QUEUED_RUN.recordId });
        setChecked(element, 'm1', true);
        await flushPromises();

        expect(byId(element, 'active-run-note')).not.toBeNull();
        expect(byId(element, 'sync-selected').disabled).toBe(true);

        byId(element, 'open-active-run').click();
        await flushPromises();

        expect(getRun).toHaveBeenCalledWith({ recordId: QUEUED_RUN.recordId });
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('status');
    });

    // ------------------------------------------------------------ status and polling
    it('polls the run until it is final, then loads its results and stops polling', async () => {
        jest.useFakeTimers();
        LightningConfirm.open.mockResolvedValue(true);
        startSyncForMilestones.mockResolvedValue(QUEUED_RUN);
        getRun.mockResolvedValue(FINAL_RUN);
        getRunItems.mockResolvedValue(ITEMS);
        const element = await mountReady();
        setChecked(element, 'm1', true);
        await flushPromises();
        byId(element, 'sync-selected').click();
        await flushPromises();
        expect(byId(element, 'run-status').textContent).toBe('Waiting to start');
        expect(getRun).not.toHaveBeenCalled();

        jest.advanceTimersByTime(15000);
        await flushPromises();

        expect(getRun).toHaveBeenCalledTimes(1);
        expect(getRun).toHaveBeenCalledWith({ recordId: QUEUED_RUN.recordId });
        expect(byId(element, 'run-status').textContent).toBe('Completed with issues');
        expect(byId(element, 'polling-note')).toBeNull();
        expect(getRunItems).toHaveBeenCalledWith({ runRecordId: QUEUED_RUN.recordId, outcomeFilter: null });
        expect(byId(element, 'items-table')).not.toBeNull();

        jest.advanceTimersByTime(60000);
        await flushPromises();
        expect(getRun).toHaveBeenCalledTimes(1);
    });

    it('keeps polling while the run is still running', async () => {
        jest.useFakeTimers();
        LightningConfirm.open.mockResolvedValue(true);
        startSyncForMilestones.mockResolvedValue(QUEUED_RUN);
        getRun.mockResolvedValue({ ...QUEUED_RUN, status: 'RUNNING' });
        const element = await mountReady();
        setChecked(element, 'm1', true);
        await flushPromises();
        byId(element, 'sync-selected').click();
        await flushPromises();

        jest.advanceTimersByTime(15000);
        await flushPromises();
        jest.advanceTimersByTime(15000);
        await flushPromises();

        expect(getRun).toHaveBeenCalledTimes(2);
        expect(byId(element, 'run-status').textContent).toBe('Running');
        expect(getRunItems).not.toHaveBeenCalled();
    });

    it('opens the run named in the page link on the Status tab', async () => {
        const element = await mountReady();

        await openRunViaLink(element, FINAL_RUN, ITEMS);

        expect(getRun).toHaveBeenCalledWith({ recordId: FINAL_RUN.recordId });
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('status');
        expect(byId(element, 'run-name').textContent).toBe('EPSR-00001');
        expect(byId(element, 'run-duration').textContent).toContain('1 min 15 s');
        expect(byId(element, 'count-tiles')).not.toBeNull();
    });

    it('explains a conflict', async () => {
        const element = await mountReady();

        await openRunViaLink(element, { ...FINAL_RUN, status: 'CONFLICT', retryableCount: 0 }, []);

        expect(byId(element, 'conflict-note')).not.toBeNull();
        expect(byId(element, 'no-items')).not.toBeNull();
    });

    it('filters the results by outcome', async () => {
        const element = await mountReady();
        await openRunViaLink(element, FINAL_RUN, ITEMS);
        getRunItems.mockClear();

        byId(element, 'outcome-filter').dispatchEvent(new CustomEvent('change', { detail: { value: 'FAILED' } }));
        await flushPromises();

        expect(getRunItems).toHaveBeenCalledWith({ runRecordId: FINAL_RUN.recordId, outcomeFilter: 'FAILED' });
    });

    // ------------------------------------------------------------ retry
    it('retries the retryable items of a finished run after confirmation', async () => {
        LightningConfirm.open.mockResolvedValue(true);
        retryRun.mockResolvedValue({ ...QUEUED_RUN, recordId: 'a02000000000002AAA', name: 'EPSR-00002' });
        const element = await mountReady();
        await openRunViaLink(element, FINAL_RUN, ITEMS);
        const button = byId(element, 'retry-run');
        expect(button.disabled).toBe(false);
        expect(button.label).toBe('Retry failed items (2)');

        button.click();
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(retryRun).toHaveBeenCalledWith({ runRecordId: FINAL_RUN.recordId });
        expect(byId(element, 'run-name').textContent).toBe('EPSR-00002');
    });

    it('does not retry when the confirmation is cancelled', async () => {
        LightningConfirm.open.mockResolvedValue(false);
        const element = await mountReady();
        await openRunViaLink(element, FINAL_RUN, ITEMS);

        byId(element, 'retry-run').click();
        await flushPromises();

        expect(retryRun).not.toHaveBeenCalled();
    });

    it('disables Retry run when nothing can be retried', async () => {
        const element = await mountReady();

        await openRunViaLink(element, { ...FINAL_RUN, retryableCount: 0 }, ITEMS);

        expect(byId(element, 'retry-run').disabled).toBe(true);
    });

    it('disables Retry run while another sync is running', async () => {
        const element = await mountReady({ ...SETTINGS, activeRunRecordId: 'a02000000000009AAA' });

        await openRunViaLink(element, FINAL_RUN, ITEMS);

        expect(byId(element, 'retry-run').disabled).toBe(true);
    });

    it('retries only the selected items that can be retried', async () => {
        LightningConfirm.open.mockResolvedValue(true);
        retryMilestones.mockResolvedValue({ ...QUEUED_RUN, recordId: 'a02000000000003AAA', name: 'EPSR-00003' });
        const element = await mountReady();
        await openRunViaLink(element, FINAL_RUN, ITEMS);
        expect(byId(element, 'retry-selected').disabled).toBe(true);

        // The user ticks all three results: one retryable, one needs a data fix, one is blocked.
        byId(element, 'items-table').dispatchEvent(new CustomEvent('rowselection', { detail: { selectedRows: ITEMS } }));
        await flushPromises();

        expect(byId(element, 'retry-selected').label).toBe('Retry selected (1)');
        expect(byId(element, 'retry-selected').disabled).toBe(false);
        expect(byId(element, 'retry-hint').textContent).toContain('2 selected item(s) cannot be retried');

        byId(element, 'retry-selected').click();
        await flushPromises();

        expect(retryMilestones).toHaveBeenCalledWith({ milestoneIds: ['m1'] });
        expect(byId(element, 'run-name').textContent).toBe('EPSR-00003');
    });

    it('keeps Retry selected off when only items that need a data fix are selected', async () => {
        const element = await mountReady();
        await openRunViaLink(element, FINAL_RUN, ITEMS);

        byId(element, 'items-table').dispatchEvent(new CustomEvent('rowselection', { detail: { selectedRows: [ITEMS[1], ITEMS[2]] } }));
        await flushPromises();

        expect(byId(element, 'retry-selected').disabled).toBe(true);
        expect(byId(element, 'retry-selected').label).toBe('Retry selected (0)');
    });

    // ------------------------------------------------------------ history
    it('loads the history when the History tab opens', async () => {
        getHistory.mockResolvedValue([{ ...FINAL_RUN, startedAt: '2026-12-08T10:00:00.000Z' }]);
        const element = await mountReady();

        activateTab(element, 'history');
        await flushPromises();

        expect(getHistory).toHaveBeenCalledWith({ limitSize: 20 });
        const table = byId(element, 'history-table');
        expect(table.data[0].statusText).toBe('Completed with issues');
        expect(table.data[0].dryRunText).toBeUndefined();
        expect(table.data[0].durationText).toBe('1 min 15 s');
    });

    it('says so when there is no history', async () => {
        getHistory.mockResolvedValue([]);
        const element = await mountReady();

        activateTab(element, 'history');
        await flushPromises();

        expect(byId(element, 'no-history')).not.toBeNull();
    });

    it('opens a run from the History row action', async () => {
        getHistory.mockResolvedValue([FINAL_RUN]);
        getRun.mockResolvedValue(FINAL_RUN);
        getRunItems.mockResolvedValue(ITEMS);
        const element = await mountReady();
        activateTab(element, 'history');
        await flushPromises();

        byId(element, 'history-table').dispatchEvent(new CustomEvent('rowaction', { detail: { action: { name: 'view' }, row: FINAL_RUN } }));
        await flushPromises();

        expect(getRun).toHaveBeenCalledWith({ recordId: FINAL_RUN.recordId });
        expect(element.shadowRoot.querySelector('lightning-tabset').activeTabValue).toBe('status');
    });

    it('retries from the History row action after confirmation', async () => {
        LightningConfirm.open.mockResolvedValue(true);
        getHistory.mockResolvedValue([FINAL_RUN]);
        retryRun.mockResolvedValue({ ...QUEUED_RUN, recordId: 'a02000000000004AAA', name: 'EPSR-00004' });
        const element = await mountReady();
        activateTab(element, 'history');
        await flushPromises();

        byId(element, 'history-table').dispatchEvent(new CustomEvent('rowaction', { detail: { action: { name: 'retry' }, row: FINAL_RUN } }));
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(retryRun).toHaveBeenCalledWith({ runRecordId: FINAL_RUN.recordId });
    });

    it('offers Retry in the History row actions only for finished runs with retryable items', async () => {
        getHistory.mockResolvedValue([FINAL_RUN]);
        const element = await mountReady();
        activateTab(element, 'history');
        await flushPromises();

        const actionColumn = byId(element, 'history-table').columns.find((column) => column.type === 'action');
        const offered = (row) => {
            let actions;
            actionColumn.typeAttributes.rowActions(row, (result) => {
                actions = result.map((a) => a.name);
            });
            return actions;
        };

        expect(offered({ isTerminal: true, retryableCount: 2 })).toEqual(['view', 'retry']);
        expect(offered({ isTerminal: true, retryableCount: 0 })).toEqual(['view']);
        expect(offered({ isTerminal: false, retryableCount: 2 })).toEqual(['view']);
    });
});
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync
