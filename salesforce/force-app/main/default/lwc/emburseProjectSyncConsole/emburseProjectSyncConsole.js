// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
import { LightningElement, wire } from 'lwc';
import { CurrentPageReference, NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import { getPicklistValues } from 'lightning/uiObjectInfoApi';
import { refreshApex } from '@salesforce/apex';
import MILESTONE_STATUS_FIELD from '@salesforce/schema/pse__Milestone__c.pse__Status__c';
import { canRunProjectSync, canAdminProjectSync } from './emburseProjectSyncAccess';
import getSettings from '@salesforce/apex/EmburseProjectSyncController.getSettings';
import getMilestones from '@salesforce/apex/EmburseProjectSyncController.getMilestones';
import startSyncForMilestones from '@salesforce/apex/EmburseProjectSyncController.startSyncForMilestones';
import retryRun from '@salesforce/apex/EmburseProjectSyncController.retryRun';
import retryMilestones from '@salesforce/apex/EmburseProjectSyncController.retryMilestones';
import getRun from '@salesforce/apex/EmburseProjectSyncController.getRun';
import getHistory from '@salesforce/apex/EmburseProjectSyncController.getHistory';
import getRunItems from '@salesforce/apex/EmburseProjectSyncController.getRunItems';
import {
    DEFAULT_MAX_MILESTONES,
    OUTCOME_FILTER_OPTIONS,
    PAGE_SIZE,
    SYNC_FILTER_OPTIONS,
    applySelection,
    buildItemRows,
    buildMilestoneRows,
    countTiles,
    describeRun,
    durationText,
    isTerminalStatus,
    mergeRows,
    reduceError,
    retryableMilestoneIds,
    runBadgeClass,
    statusLabel
} from './emburseProjectSyncUtils';

const POLL_INTERVAL_MS = 15000;
const HISTORY_SIZE = 20;
// Default record type of an object without record types; the Milestone has only the Master record type.
/** Distance from the end of the list (pixels) at which the next page is loaded. */
const SCROLL_THRESHOLD_PX = 80;
const MASTER_RECORD_TYPE_ID = '012000000000000AAA';
const ALL = 'ALL';
const DATE_TIME_ATTRIBUTES = { year: 'numeric', month: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' };

const ITEM_COLUMNS = [
    { label: 'Milestone', fieldName: 'milestoneName', type: 'text' },
    { label: 'Result', fieldName: 'outcomeText', type: 'text', initialWidth: 170 },
    { label: 'Reason', fieldName: 'reason', type: 'text', initialWidth: 200 },
    { label: 'What it means', fieldName: 'meaning', type: 'text', wrapText: true },
    { label: 'Retry', fieldName: 'retryText', type: 'text', initialWidth: 140 },
    { label: 'Retries', fieldName: 'retryCount', type: 'number', initialWidth: 90 }
];

function historyRowActions(row, doneCallback) {
    const actions = [{ label: 'View status', name: 'view' }];
    if (row.isTerminal && row.retryableCount > 0) {
        actions.push({ label: 'Retry failed items', name: 'retry' });
    }
    doneCallback(actions);
}

const HISTORY_COLUMNS = [
    { label: 'Run', fieldName: 'name', type: 'text', initialWidth: 120 },
    { label: 'Trigger', fieldName: 'triggerType', type: 'text', initialWidth: 120 },
    { label: 'Status', fieldName: 'statusText', type: 'text' },
    { label: 'Started', fieldName: 'startedAt', type: 'date', typeAttributes: DATE_TIME_ATTRIBUTES },
    { label: 'Duration', fieldName: 'durationText', type: 'text', initialWidth: 110 },
    { label: 'In run', fieldName: 'received', type: 'number', initialWidth: 100 },
    { label: 'Held', fieldName: 'heldCount', type: 'number', initialWidth: 80 },
    { label: 'Failed', fieldName: 'failedCount', type: 'number', initialWidth: 80 },
    { label: 'Retryable', fieldName: 'retryableCount', type: 'number', initialWidth: 100 },
    { type: 'action', typeAttributes: { rowActions: historyRowActions } }
];

/**
 * Allocation Sync tab of the Emburse Sync Console (Certinia revenue milestones to Emburse allocations, CRTN-265/246).
 * Select milestones and sync them, follow the run on the Status tab, retry what failed from Status or History.
 * The daily job is backend only (EmburseProjectSyncScheduler); this component neither schedules it nor mentions it.
 * The milestone list is one scrolling list: the next page is loaded and appended when the user scrolls near the end.
 * Operators need the custom permission Emburse_Project_Sync_Run (or the admin one); Apex checks the same permissions.
 */
export default class EmburseProjectSyncConsole extends NavigationMixin(LightningElement) {
    itemColumns = ITEM_COLUMNS;
    historyColumns = HISTORY_COLUMNS;
    syncFilterOptions = SYNC_FILTER_OPTIONS;
    outcomeFilterOptions = OUTCOME_FILTER_OPTIONS;

    activeTab = 'select';
    settings;
    accessError;
    isLoading = true;
    isBusy = false;

    searchText = '';
    appliedSearch = '';
    statusFilter = ALL;
    syncFilter = ALL;
    pageNumber = 1;
    selectedIds = [];
    selectionNote = '';
    page;
    loadedRows = [];
    loadingMore = false;
    listError;
    statusOptions = [{ label: 'All statuses', value: ALL }];

    currentRun;
    itemRows = [];
    itemsLoaded = false;
    outcomeFilter = ALL;
    selectedItemIds = [];
    history = [];

    _wiredPage;
    _capped = false;
    _refreshAfterReset = false;
    _pollTimer;
    _openedRunId;

    // ---------------------------------------------------------------- wires

    @wire(CurrentPageReference)
    applyPageReference(pageReference) {
        const runId = pageReference && pageReference.state ? pageReference.state.c__syncRun : undefined;
        if (runId && runId !== this._openedRunId) {
            this._openedRunId = runId;
            this.openRun(runId);
        }
    }

    @wire(getPicklistValues, { recordTypeId: MASTER_RECORD_TYPE_ID, fieldApiName: MILESTONE_STATUS_FIELD })
    wiredStatusValues({ data }) {
        if (data && Array.isArray(data.values)) {
            this.statusOptions = [{ label: 'All statuses', value: ALL }, ...data.values.map((v) => ({ label: v.label, value: v.value }))];
        }
    }

    // The wire waits (an undefined parameter) until the user has access and the settings are loaded.
    @wire(getMilestones, {
        searchTerm: '$appliedSearch',
        statusFilter: '$wireStatusFilter',
        syncFilter: '$syncFilter',
        pageSize: '$wirePageSize',
        pageNumber: '$wirePageNumber'
    })
    wiredMilestones(result) {
        this._wiredPage = result;
        if (result.data) {
            const data = result.data;
            this.page = data;
            this.listError = undefined;
            // Infinite scroll: page 1 replaces the list, every later page is appended (a row is never shown twice).
            this.loadedRows = !data.pageNumber || data.pageNumber <= 1 ? [...(data.rows || [])] : mergeRows(this.loadedRows, data.rows);
            if (data.pageNumber && data.pageNumber < this.pageNumber) {
                // Apex clamps the page to its offset limit: there is nothing more to load.
                this._capped = true;
            }
            this.loadingMore = false;
            if (this._refreshAfterReset && (!data.pageNumber || data.pageNumber <= 1)) {
                this._refreshAfterReset = false;
                refreshApex(this._wiredPage);
            }
        } else if (result.error) {
            this.page = undefined;
            this.loadedRows = [];
            this.loadingMore = false;
            this.listError = reduceError(result.error);
        }
    }

    connectedCallback() {
        if (!this.hasPermission) {
            this.accessError = 'You do not have permission to use Allocation Sync. Ask your administrator for the Emburse Project Sync permission set.';
            this.isLoading = false;
            return;
        }
        this.loadSettings(true);
    }

    disconnectedCallback() {
        this.stopPolling();
    }

    // ---------------------------------------------------------------- getters

    get hasPermission() {
        return canRunProjectSync() || canAdminProjectSync();
    }

    get hasAccess() {
        return this.hasPermission && !this.accessError && !!this.settings;
    }

    get environmentLabel() {
        if (!this.settings) {
            return '';
        }
        return this.settings.isSandbox ? 'Sandbox' : 'Production';
    }

    get maxMilestones() {
        return this.settings && this.settings.maxMilestones ? this.settings.maxMilestones : DEFAULT_MAX_MILESTONES;
    }

    get wirePageSize() {
        return this.hasAccess ? PAGE_SIZE : undefined;
    }

    get wirePageNumber() {
        return this.hasAccess ? this.pageNumber : undefined;
    }

    get wireStatusFilter() {
        return this.hasAccess ? (this.statusFilter === ALL ? '' : this.statusFilter) : undefined;
    }

    /** What this tab is for and what the sync does in the background, shown on the Fix and sync again tab. */
    get processText() {
        return 'Milestones sync to Emburse by themselves when they are created or changed, and once a day. This list only shows milestones that did not sync (failed, held or skipped), for example because data is missing or Emburse was not available. Fix the cause if there is one, then select them and sync again. Only revenue milestones are synced. For each milestone the sync first checks that the approver and the people on its assignments exist in Emburse, with their entities (subsidiary, cost center, practice). A missing person or entity is created first, and then the allocation is sent.';
    }

    get hasActiveRun() {
        return !!(this.settings && this.settings.activeRunRecordId);
    }

    get rows() {
        return buildMilestoneRows(this.loadedRows, this.selectedIds);
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    get isListLoading() {
        return !this.page && !this.listError;
    }

    get totalText() {
        return this.page ? `${this.page.total} milestones` : '';
    }

    /** True while more milestones can be loaded by scrolling. */
    get hasMore() {
        return !this._capped && !!this.page && this.loadedRows.length < this.page.total;
    }

    get selectedCount() {
        return this.selectedIds.length;
    }

    get selectionText() {
        return `${this.selectedCount} selected`;
    }

    get syncDisabled() {
        return this.isBusy || this.hasActiveRun || this.selectedCount === 0;
    }

    get clearDisabled() {
        return this.selectedCount === 0;
    }

    get syncLabel() {
        return 'Sync selected to Emburse';
    }

    get pageAllChecked() {
        const selectable = this.rows.filter((row) => !row.disabled);
        return selectable.length > 0 && selectable.every((row) => row.checked);
    }

    get pageAllDisabled() {
        return this.rows.every((row) => row.disabled);
    }

    get hasCurrentRun() {
        return !!this.currentRun;
    }

    get isCurrentRunFinal() {
        return !!this.currentRun && isTerminalStatus(this.currentRun.status);
    }

    get isPolling() {
        return this.hasCurrentRun && !this.isCurrentRunFinal;
    }

    get isConflict() {
        return !!this.currentRun && this.currentRun.status === 'CONFLICT';
    }

    get runStatusText() {
        return this.currentRun ? statusLabel(this.currentRun.status) : '';
    }

    get runBadgeClass() {
        return runBadgeClass(this.currentRun ? this.currentRun.status : '');
    }

    get runSummary() {
        return describeRun(this.currentRun);
    }

    get runDurationText() {
        return this.isCurrentRunFinal ? durationText(this.currentRun.durationSeconds) : '';
    }

    get countItems() {
        return countTiles(this.currentRun);
    }

    get retryOfText() {
        return this.currentRun && this.currentRun.retryOfName ? `Retry of ${this.currentRun.retryOfName} (attempt ${this.currentRun.retryAttempt || 1})` : '';
    }

    get hasItems() {
        return this.itemRows.length > 0;
    }

    get canRetryRun() {
        return this.isCurrentRunFinal && (this.currentRun.retryableCount || 0) > 0 && !this.hasActiveRun && !this.isBusy;
    }

    get retryRunDisabled() {
        return !this.canRetryRun;
    }

    get runTriggerText() {
        if (!this.currentRun) {
            return '';
        }
        return `Started by: ${this.currentRun.triggerType}.`;
    }

    get retryRunLabel() {
        return `Retry failed items (${this.currentRun ? this.currentRun.retryableCount || 0 : 0})`;
    }

    get retryableSelectedIds() {
        return retryableMilestoneIds(this.itemRows, this.selectedItemIds);
    }

    get retrySelectedDisabled() {
        return this.isBusy || this.hasActiveRun || this.retryableSelectedIds.length === 0;
    }

    get retrySelectedLabel() {
        return `Retry selected (${this.retryableSelectedIds.length})`;
    }

    get retrySelectedHint() {
        const notRetryable = this.selectedItemIds.length - this.itemRows.filter((i) => this.selectedItemIds.includes(i.itemId) && i.retryClass === 'RETRYABLE').length;
        return notRetryable > 0
            ? `${notRetryable} selected item(s) cannot be retried: they need a data fix or are blocked. Only items marked "Can be retried" are sent again.`
            : '';
    }

    get hasHistory() {
        return this.history.length > 0;
    }

    // ---------------------------------------------------------------- loading

    async loadSettings(initial) {
        try {
            this.settings = await getSettings();
            this.accessError = undefined;
        } catch (error) {
            if (initial) {
                this.accessError = reduceError(error);
            } else {
                this.showError('Could not refresh the settings', error);
            }
        } finally {
            this.isLoading = false;
        }
    }

    async loadHistory() {
        try {
            const rows = await getHistory({ limitSize: HISTORY_SIZE });
            this.history = (rows || []).map((row) => ({
                ...row,
                statusText: statusLabel(row.status),
                durationText: durationText(row.durationSeconds)
            }));
        } catch (error) {
            this.showError('Could not load the history', error);
        }
    }

    async loadItems() {
        if (!this.currentRun) {
            return;
        }
        try {
            const items = await getRunItems({
                runRecordId: this.currentRun.recordId,
                outcomeFilter: this.outcomeFilter === ALL ? null : this.outcomeFilter
            });
            this.itemRows = buildItemRows(items);
            this.selectedItemIds = [];
            this.itemsLoaded = true;
        } catch (error) {
            this.showError('Could not load the results', error);
        }
    }

    refreshMilestones() {
        // The list is one scrolling list of several pages: reload it from the first page so no stale page stays.
        if (this.pageNumber !== 1) {
            this._refreshAfterReset = true;
            this.resetList();
            return undefined;
        }
        if (this._wiredPage) {
            return refreshApex(this._wiredPage);
        }
        return undefined;
    }

    // ---------------------------------------------------------------- tabs

    handleTabActive(event) {
        const tab = event.target.value;
        if (tab === this.activeTab) {
            return;
        }
        this.activeTab = tab;
        if (tab === 'history') {
            this.loadHistory();
        } else if (tab === 'select') {
            this.loadSettings(false);
            this.refreshMilestones();
        } else if (tab === 'status' && !this.currentRun) {
            this.loadLatestRun();
        }
    }

    async loadLatestRun() {
        try {
            const run = await getRun({ recordId: null });
            if (run) {
                this.applyRun(run);
                this.startPolling();
                if (this.isCurrentRunFinal) {
                    this.loadItems();
                }
            }
        } catch (error) {
            this.showError('Could not load the latest sync', error);
        }
    }

    // ---------------------------------------------------------------- select and sync

    handleSearchChange(event) {
        this.searchText = event.target.value;
    }

    handleSearchKey(event) {
        if (event.key === 'Enter') {
            this.applySearch();
        }
    }

    handleSearchClick() {
        this.applySearch();
    }

    applySearch() {
        const term = (this.searchText || '').trim();
        if (term !== this.appliedSearch) {
            this.appliedSearch = term;
            this.resetList();
        }
    }

    handleStatusFilterChange(event) {
        this.statusFilter = event.detail.value;
        this.resetList();
    }

    handleSyncFilterChange(event) {
        this.syncFilter = event.detail.value;
        this.resetList();
    }

    /** Back to the first page of the list (a new search, filter or reload). */
    resetList() {
        this.pageNumber = 1;
        this._capped = false;
        this.loadingMore = false;
    }

    /** Loads the next page when the list is scrolled near its end. */
    handleListScroll(event) {
        const list = event.target;
        if (!this.hasMore || this.loadingMore || !list) {
            return;
        }
        if (list.scrollTop + list.clientHeight >= list.scrollHeight - SCROLL_THRESHOLD_PX) {
            this.loadingMore = true;
            this.pageNumber += 1;
        }
    }

    handleRowCheck(event) {
        const id = event.target.dataset.id;
        this.updateSelection([id], event.target.checked ? [id] : []);
    }

    handlePageCheck(event) {
        const pageIds = this.rows.filter((row) => !row.disabled).map((row) => row.milestoneId);
        this.updateSelection(pageIds, event.target.checked ? pageIds : []);
    }

    updateSelection(affectedIds, checkedIds) {
        const { selected, limited } = applySelection(this.selectedIds, affectedIds, checkedIds, this.maxMilestones);
        this.selectedIds = selected;
        this.selectionNote = limited ? `You can sync at most ${this.maxMilestones} milestones at a time. The rest were not selected.` : '';
    }

    handleClearSelection() {
        this.selectedIds = [];
        this.selectionNote = '';
    }

    async handleSync() {
        if (this.syncDisabled) {
            return;
        }
        const ids = [...this.selectedIds];
        const confirmed = await LightningConfirm.open({
            message: `Sync ${ids.length} revenue milestone(s) to Emburse now? The people and entities they need are checked and created first, then the allocations are sent.`,
            label: 'Confirm sync',
            variant: 'header',
            theme: 'warning'
        });
        if (!confirmed) {
            return;
        }
        await this.launch(() => startSyncForMilestones({ milestoneIds: ids }));
    }

    // ---------------------------------------------------------------- retry

    async handleRetryRun() {
        if (!this.canRetryRun) {
            return;
        }
        const runRecordId = this.currentRun.recordId;
        if (!(await this.confirmRetry(this.currentRun.retryableCount))) {
            return;
        }
        await this.launch(() => retryRun({ runRecordId }));
    }

    async handleRetrySelected() {
        const ids = this.retryableSelectedIds;
        if (this.retrySelectedDisabled || ids.length === 0) {
            return;
        }
        if (!(await this.confirmRetry(ids.length))) {
            return;
        }
        await this.launch(() => retryMilestones({ milestoneIds: ids }));
    }

    confirmRetry(count) {
        return LightningConfirm.open({
            message: `Send ${count} failed milestone(s) to Emburse again? Only items marked "Can be retried" are sent.`,
            label: 'Confirm retry',
            variant: 'header',
            theme: 'warning'
        });
    }

    // ---------------------------------------------------------------- run status and polling

    async launch(apexCall) {
        this.isBusy = true;
        try {
            const run = await apexCall();
            this.applyRun(run);
            this.selectedIds = [];
            this.selectionNote = '';
            this.activeTab = 'status';
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Sync queued',
                    message: `${run.name} was queued. The status refreshes automatically.`,
                    variant: 'success'
                })
            );
            this.startPolling();
            this.loadSettings(false);
        } catch (error) {
            this.showError('The sync was not started', error);
        } finally {
            this.isBusy = false;
        }
    }

    applyRun(run) {
        this.currentRun = run;
        this.itemRows = [];
        this.itemsLoaded = false;
        this.selectedItemIds = [];
        this.outcomeFilter = ALL;
    }

    async openRun(recordId) {
        try {
            const run = await getRun({ recordId });
            if (!run) {
                return;
            }
            this.applyRun(run);
            this.activeTab = 'status';
            this.startPolling();
            if (this.isCurrentRunFinal) {
                this.loadItems();
            }
        } catch (error) {
            this.showError('Could not load the sync', error);
        }
    }

    startPolling() {
        this.stopPolling();
        if (!this.isPolling) {
            return;
        }
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._pollTimer = setTimeout(() => this.pollOnce(), POLL_INTERVAL_MS);
    }

    stopPolling() {
        if (this._pollTimer) {
            clearTimeout(this._pollTimer);
            this._pollTimer = undefined;
        }
    }

    async pollOnce() {
        this._pollTimer = undefined;
        try {
            const run = await getRun({ recordId: this.currentRun.recordId });
            this.currentRun = run;
        } catch (error) {
            this.showError('The status refresh stopped', error);
            return;
        }
        if (this.isCurrentRunFinal) {
            this.loadSettings(false);
            this.refreshMilestones();
            this.loadItems();
        } else {
            this.startPolling();
        }
    }

    async handleRefreshStatus() {
        if (!this.currentRun) {
            return;
        }
        try {
            this.currentRun = await getRun({ recordId: this.currentRun.recordId });
            this.startPolling();
            if (this.isCurrentRunFinal) {
                this.loadItems();
            }
        } catch (error) {
            this.showError('Could not refresh the status', error);
        }
    }

    handleOutcomeFilterChange(event) {
        this.outcomeFilter = event.detail.value;
        return this.loadItems();
    }

    handleItemSelection(event) {
        this.selectedItemIds = (event.detail.selectedRows || []).map((row) => row.itemId);
    }

    handleOpenActiveRun() {
        if (this.settings && this.settings.activeRunRecordId) {
            this.openRun(this.settings.activeRunRecordId);
        }
    }

    handleOpenRunRecord() {
        if (!this.currentRun) {
            return;
        }
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: this.currentRun.recordId, objectApiName: 'Emburse_Project_Sync_Run__c', actionName: 'view' }
        });
    }

    // ---------------------------------------------------------------- history

    handleRefreshHistory() {
        return this.loadHistory();
    }

    async handleHistoryRowAction(event) {
        const { action, row } = event.detail;
        if (action.name === 'view') {
            await this.openRun(row.recordId);
        } else if (action.name === 'retry') {
            if (!(await this.confirmRetry(row.retryableCount))) {
                return;
            }
            await this.launch(() => retryRun({ runRecordId: row.recordId }));
        }
    }

    // ---------------------------------------------------------------- toast

    showError(title, error) {
        this.dispatchEvent(new ShowToastEvent({ title, message: reduceError(error), variant: 'error', mode: 'sticky' }));
    }
}
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync
