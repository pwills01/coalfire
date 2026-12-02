import { LightningElement, wire } from 'lwc';
import { CurrentPageReference, NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import { getRecord } from 'lightning/uiRecordApi';
import getSettings from '@salesforce/apex/EmburseImportController.getSettings';
import startStandardRun from '@salesforce/apex/EmburseImportController.startStandardRun';
import startRunByReportIds from '@salesforce/apex/EmburseImportController.startRunByReportIds';
import getRun from '@salesforce/apex/EmburseImportController.getRun';
import getHistory from '@salesforce/apex/EmburseImportController.getHistory';
import rescheduleJob from '@salesforce/apex/EmburseImportController.rescheduleJob';
import {
    COUNT_DEFINITIONS,
    DAY_CODES,
    describeDays,
    describeRun,
    formatClock,
    reasonMeaning,
    isTerminalStatus,
    parseExceptions,
    reduceError,
    shiftDays,
    splitDays,
    statusLabel,
    durationText,
    statusListText,
    timeZoneLabel,
    timeZoneShortLabel,
    validateFilterIds,
    validateReportIds,
    zonedParts
} from './emburseImportUtils';

const POLL_INTERVAL_MS = 15000;
const BUSINESS_TIME_ZONE = 'America/New_York';
const HISTORY_SIZE = 20;
// The report owner is a Contact (a resource). Its Employee ID is the Emburse employee id that the import filters on.
const OWNER_FIELDS = ['Contact.Employee_ID__c'];
// CRTN-234/245 2026-11-27: the milestone filter stays built but hidden until the client confirms how it should work.
// Set to true to show the field again (also re-enable the two skipped Jest tests).
const SHOW_MILESTONE_FILTER = false;

const EXCEPTION_COLUMNS = [
    { label: 'Line key', fieldName: 'lineKey', type: 'text' },
    { label: 'Outcome', fieldName: 'outcome', type: 'text', initialWidth: 140 },
    { label: 'Reason', fieldName: 'reason', type: 'text', initialWidth: 220 },
    { label: 'What it means', fieldName: 'meaning', type: 'text', wrapText: true }
];

const DATE_TIME_ATTRIBUTES = { year: 'numeric', month: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' };

const HISTORY_COLUMNS = [
    { label: 'Run', fieldName: 'name', type: 'text', initialWidth: 120 },
    { label: 'Trigger', fieldName: 'triggerType', type: 'text' },
    { label: 'Status', fieldName: 'status', type: 'text' },
    { label: 'Started', fieldName: 'startedAt', type: 'date', typeAttributes: DATE_TIME_ATTRIBUTES },
    { label: 'Duration', fieldName: 'durationText', type: 'text', initialWidth: 110 },
    { label: 'Received', fieldName: 'received', type: 'number', initialWidth: 100 },
    { label: 'Created', fieldName: 'createdCount', type: 'number', initialWidth: 100 },
    { label: 'Updated', fieldName: 'updatedCount', type: 'number', initialWidth: 100 },
    { label: 'Failed', fieldName: 'failed', type: 'number', initialWidth: 90 },
    { type: 'action', typeAttributes: { rowActions: [{ label: 'View status', name: 'view' }] } }
];

export default class EmburseImportConsole extends NavigationMixin(LightningElement) {
    exceptionColumns = EXCEPTION_COLUMNS;
    historyColumns = HISTORY_COLUMNS;

    activeTab = 'run';
    settings;
    accessError;
    currentRun;
    exceptionRows = [];
    history = [];
    isLoading = true;
    isBusy = false;

    lastRun;

    reportIdsText = '';
    ownerContactId;
    ownerEmployeeId = '';
    ownerError = '';
    milestoneKeysText = '';
    byReportDryRun = false;

    adminHour = 10;
    adminMinute = 0;
    adminDays = [];
    adminEnabled = false;
    formReady = false;
    formValues = { hour: 0, minute: 0, days: '', enabled: false };

    _pollTimer;

    /**
     * Opens the tab named in the link, for example the toast on the Expense Report links to ?c__tab=status.
     * Only the tabs every user has are accepted; the Import Scheduler tab is never opened from a link.
     */
    @wire(CurrentPageReference)
    applyPageReference(pageReference) {
        const requested = pageReference && pageReference.state ? pageReference.state.c__tab : undefined;
        if (!['run', 'byReport', 'status', 'history'].includes(requested)) {
            return;
        }
        this.activeTab = requested;
        if (requested === 'status') {
            this.loadLatestRun();
        } else if (requested === 'history') {
            this.loadHistory();
        }
    }

    connectedCallback() {
        this.loadSettings(true);
    }

    disconnectedCallback() {
        this.stopPolling();
    }

    // ---------------------------------------------------------------- getters

    get hasAccess() {
        return !this.accessError;
    }

    get isAdmin() {
        return !!(this.settings && this.settings.isAdmin);
    }

    get environmentLabel() {
        if (!this.settings) {
            return '';
        }
        return this.settings.isSandbox ? 'Sandbox' : 'Production';
    }

    get showDryRun() {
        return !!(this.settings && this.settings.showDryRun);
    }

    get statusText() {
        return statusListText(this.settings ? this.settings.manualLineStatuses : '');
    }

    get scheduledStatusText() {
        return statusListText(this.settings ? this.settings.scheduledLineStatuses : '');
    }

    get importCriteria() {
        const days = this.settings ? this.settings.lookbackDays : '';
        return [
            { key: 'status', text: `Expenses with the Emburse status: ${this.statusText}` },
            { key: 'window', text: `Reports submitted in the last ${days} days` },
            { key: 'target', text: 'Written to Certinia as one expense report per Emburse report, with its project and milestone' }
        ];
    }

    get hasLastRun() {
        return !!this.lastRun;
    }

    get lastRunStatusText() {
        return this.lastRun ? statusLabel(this.lastRun.status) : '';
    }

    get lastRunBadgeClass() {
        const status = this.lastRun ? this.lastRun.status : '';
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

    get lastRunTiles() {
        const run = this.lastRun;
        if (!run) {
            return [];
        }
        const value = (number) => (number === null || number === undefined ? 0 : number);
        return [
            { label: 'Created', value: value(run.createdCount) },
            { label: 'Corrected', value: value(run.adjusted) + value(run.updatedCount) },
            { label: 'Not imported', value: value(run.excluded) + value(run.rejected) + value(run.skippedDuplicate) },
            { label: 'Failed', value: value(run.failed) }
        ];
    }

    get hasActiveRun() {
        return !!(this.settings && this.settings.activeRunRecordId);
    }

    get runDisabled() {
        return this.isBusy || this.hasActiveRun;
    }

    get lookbackText() {
        const days = this.settings ? this.settings.lookbackDays : '';
        return `Imports ${this.statusText} expenses of reports submitted in the last ${days} days.`;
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

    get hasExceptions() {
        return this.exceptionRows.length > 0;
    }

    get hasHistory() {
        return this.history.length > 0;
    }

    get countItems() {
        const run = this.currentRun;
        if (!run) {
            return [];
        }
        return COUNT_DEFINITIONS.map((definition) => {
            const value = run[definition.key];
            return {
                key: definition.key,
                label: definition.label,
                caption: definition.caption,
                help: definition.help,
                value: value === null || value === undefined ? 0 : value
            };
        });
    }

    get countDefinitions() {
        return COUNT_DEFINITIONS;
    }

    get currentRunDurationText() {
        return this.currentRun && isTerminalStatus(this.currentRun.status) ? durationText(this.currentRun.durationSeconds) : '';
    }

    get runSummary() {
        return describeRun(this.currentRun);
    }

    get modeText() {
        if (!this.currentRun) {
            return '';
        }
        return this.currentRun.dryRun ? 'Dry run (nothing written to Certinia)' : 'Import into Certinia';
    }

    get adminTime() {
        const pad = (value) => String(Number(value) || 0).padStart(2, '0');
        return `${pad(this.adminHour)}:${pad(this.adminMinute)}:00.000`;
    }

    get timeLabel() {
        return `Start time (${timeZoneShortLabel(this.timeZoneName)})`;
    }

    get timeZoneName() {
        return this.settings && this.settings.userTimeZone ? this.settings.userTimeZone : '';
    }

    get timeZoneDisplay() {
        return timeZoneLabel(this.timeZoneName);
    }

    get dayItems() {
        return DAY_CODES.map((code) => ({
            code,
            label: code.charAt(0) + code.slice(1).toLowerCase(),
            checked: this.adminDays.includes(code)
        }));
    }

    get jobStateText() {
        if (!this.settings) {
            return '';
        }
        return this.settings.jobScheduled ? 'The scheduled import is switched on.' : 'The scheduled import is not scheduled.';
    }

    get hasSchedule() {
        const st = this.settings;
        return !!(st && st.jobScheduled && st.scheduledHour !== undefined && st.scheduledHour !== null);
    }

    /** Current schedule as stored in the job: time and days in the zone of the job. */
    get currentScheduleTitle() {
        if (!this.hasSchedule) {
            return 'Nothing is scheduled';
        }
        const st = this.settings;
        const days = describeDays(splitDays(st.scheduledDays));
        return `${days} at ${formatClock(st.scheduledHour, st.scheduledMinute)} ${timeZoneShortLabel(st.scheduledTimeZone)}`;
    }

    get currentScheduleNote() {
        if (!this.hasSchedule) {
            return 'Choose a time and the days, switch Scheduled on and press Start schedule.';
        }
        const next = this.nextImportText;
        return next ? `Next import: ${next}` : '';
    }

    /** Next run shown in the business time zone and, when different, in the user's zone. */
    get nextImportText() {
        const value = this.settings && this.settings.nextFireTime;
        if (!value) {
            return '';
        }
        const show = (zone) =>
            new Intl.DateTimeFormat('en-US', {
                timeZone: zone,
                weekday: 'short',
                month: 'short',
                day: '2-digit',
                year: 'numeric',
                hour: 'numeric',
                minute: '2-digit'
            }).format(new Date(value));
        const abbreviation = (zone) => timeZoneShortLabel(zone).split(' ')[0];
        try {
            const business = `${show(BUSINESS_TIME_ZONE)} ${abbreviation(BUSINESS_TIME_ZONE)}`;
            if (this.timeZoneName && this.timeZoneName !== BUSINESS_TIME_ZONE) {
                return `${business} (${show(this.timeZoneName)} ${abbreviation(this.timeZoneName)})`;
            }
            return business;
        } catch (e) {
            return '';
        }
    }

    get hasUnsavedChanges() {
        if (!this.settings || !this.formReady) {
            return false;
        }
        const saved = this.formValues;
        return (
            saved.hour !== Number(this.adminHour) ||
            saved.minute !== Number(this.adminMinute) ||
            saved.days !== DAY_CODES.filter((code) => this.adminDays.includes(code)).join(',') ||
            saved.enabled !== !!this.adminEnabled
        );
    }

    get unsavedText() {
        return this.hasSchedule
            ? 'You changed the form. The schedule above stays as it is until you press the button below.'
            : 'Nothing is scheduled yet. Press Start schedule to begin.';
    }

    get rescheduleLabel() {
        if (!this.adminEnabled) {
            return 'Switch schedule off';
        }
        return this.hasSchedule ? 'Update schedule' : 'Start schedule';
    }

    get timeZoneText() {
        const zone = this.timeZoneName;
        const mine = timeZoneShortLabel(zone) || 'your time zone';
        const business = timeZoneShortLabel(BUSINESS_TIME_ZONE);
        if (!zone || zone === BUSINESS_TIME_ZONE) {
            return `Business times are in ${business}, the same as yours. Times you enter here are in ${business}.`;
        }
        return `Business times are in ${business}. Times you enter here are in your time zone, ${mine}.`;
    }

    // ---------------------------------------------------------------- loading

    async loadSettings(initial) {
        try {
            this.settings = await getSettings();
            this.accessError = undefined;
            if (initial) {
                this.loadLastRunSummary();
            }
            if (initial) {
                this.fillFormFromSchedule();
            }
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

    /**
     * The form shows what is scheduled now (read from the job), converted to the time zone of the current user because
     * Reschedule applies the time in that zone. Without a job it falls back to the setting record.
     */
    fillFormFromSchedule() {
        const st = this.settings;
        let hour = st.startHour;
        let minute = st.startMinute;
        let days = splitDays(st.daysOfWeek);
        let enabled = false;
        if (this.hasSchedule) {
            enabled = true;
            hour = st.scheduledHour;
            minute = st.scheduledMinute;
            days = splitDays(st.scheduledDays);
            const jobZone = st.scheduledTimeZone;
            if (jobZone && st.userTimeZone && jobZone !== st.userTimeZone && st.nextFireTime) {
                const inJobZone = zonedParts(st.nextFireTime, jobZone);
                const inUserZone = zonedParts(st.nextFireTime, st.userTimeZone);
                if (inJobZone && inUserZone) {
                    hour = inUserZone.hour;
                    minute = inUserZone.minute;
                    const delta = (DAY_CODES.indexOf(inUserZone.day) - DAY_CODES.indexOf(inJobZone.day) + 14) % 7;
                    days = shiftDays(days, delta > 3 ? delta - 7 : delta);
                }
            }
        }
        this.adminHour = hour;
        this.adminMinute = minute;
        this.adminDays = days;
        this.adminEnabled = enabled;
        this.formValues = { hour: Number(hour), minute: Number(minute), days: days.join(','), enabled };
        this.formReady = true;
    }

    async loadLastRunSummary() {
        try {
            const rows = await getHistory({ limitSize: 1 });
            this.lastRun = rows && rows.length > 0 ? { ...rows[0], durationText: durationText(rows[0].durationSeconds) } : undefined;
        } catch (error) {
            this.lastRun = undefined;
        }
    }

    async loadHistory() {
        try {
            const rows = await getHistory({ limitSize: HISTORY_SIZE });
            this.history = (rows || []).map((row) => ({ ...row, durationText: durationText(row.durationSeconds) }));
        } catch (error) {
            this.showError('Could not load the history', error);
        }
    }

    // ---------------------------------------------------------------- tabs

    handleTabActive(event) {
        const tab = event.target.value;
        if (tab === this.activeTab) {
            return;
        }
        this.activeTab = tab;
        if (this.activeTab === 'history') {
            this.loadHistory();
        } else if (this.activeTab === 'run') {
            this.loadSettings(false);
            this.loadLastRunSummary();
        } else if (this.activeTab === 'status' && !this.currentRun) {
            this.loadLatestRun();
        }
    }

    async loadLatestRun() {
        try {
            const run = await getRun({ recordId: null });
            if (run) {
                this.applyRun(run);
                this.startPolling();
            }
        } catch (error) {
            this.showError('Could not load the latest import', error);
        }
    }

    // ---------------------------------------------------------------- run now

    handleRunImport() {
        return this.confirmAndStartStandard(false);
    }

    handleDryRun() {
        return this.confirmAndStartStandard(true);
    }

    async confirmAndStartStandard(dryRun) {
        const message = dryRun
            ? 'Start a dry run? Emburse is read and the result is reported, nothing is written to Certinia.'
            : `Start the import now? Emburse expenses with the status ${this.statusText} will be written to Certinia.`;
        const confirmed = await LightningConfirm.open({
            message,
            label: dryRun ? 'Confirm dry run' : 'Confirm import',
            variant: 'header',
            theme: dryRun ? 'info' : 'warning'
        });
        if (!confirmed) {
            return;
        }
        await this.launch(() => startStandardRun({ dryRun }), dryRun);
    }

    // ---------------------------------------------------------------- import by report id

    handleReportIdsChange(event) {
        this.reportIdsText = event.target.value;
        this.setFieldError('lightning-textarea[data-id="reportIds"]', '');
    }

    // Report owner: a Contact picked by the user. Its Employee ID (Contact.Employee_ID__c) is the filter sent to Mule.
    @wire(getRecord, { recordId: '$ownerContactId', fields: OWNER_FIELDS })
    wiredOwner({ data, error }) {
        if (data) {
            const field = data.fields && data.fields.Employee_ID__c;
            const employeeId = field && field.value ? String(field.value).trim() : '';
            this.ownerEmployeeId = employeeId;
            this.ownerError = employeeId ? '' : 'This contact has no Employee ID, so it cannot be used as a filter.';
        } else if (error) {
            this.ownerEmployeeId = '';
            this.ownerError = 'The report owner could not be read.';
        }
    }

    handleOwnerChange(event) {
        this.ownerContactId = event.detail.recordId || undefined;
        this.ownerEmployeeId = '';
        this.ownerError = '';
    }

    get hasReportIds() {
        return !!(this.reportIdsText && this.reportIdsText.trim());
    }

    get showMilestoneFilter() {
        return SHOW_MILESTONE_FILTER;
    }

    get hasMilestones() {
        return SHOW_MILESTONE_FILTER && !!(this.milestoneKeysText && this.milestoneKeysText.trim());
    }

    // None of the three filters is mandatory. The button needs at least one of them: report ids, report owner or milestone ids.
    get hasByReportFilter() {
        return this.hasReportIds || !!this.ownerEmployeeId || this.hasMilestones;
    }

    // Shown under the form while the button is off, so the reason is visible and announced to screen readers.
    get byReportHint() {
        if (this.hasByReportFilter) {
            return '';
        }
        return SHOW_MILESTONE_FILTER
            ? 'Enter a report id, a report owner or a milestone id to enable Import reports.'
            : 'Enter a report id or a report owner to enable Import reports.';
    }

    get byReportDisabled() {
        return this.runDisabled || !this.hasByReportFilter;
    }

    // Validation rule: a field is checked when it has input. Its message clears as soon as the input changes,
    // and is checked again when the field loses focus (blur) and on submit.
    handleReportIdsBlur() {
        this.validateReportIdsField();
    }

    handleMilestoneKeysBlur() {
        this.validateMilestoneField();
    }

    validateReportIdsField() {
        const message = this.hasReportIds ? validateReportIds(this.reportIdsText) : '';
        this.setFieldError('lightning-textarea[data-id="reportIds"]', message);
        return message;
    }

    validateMilestoneField() {
        if (!SHOW_MILESTONE_FILTER) {
            return '';
        }
        const message = validateFilterIds(this.milestoneKeysText, 'Milestone ids');
        this.setFieldError('lightning-input[data-id="milestoneKeys"]', message);
        return message;
    }

    // On a failed submit the focus moves to the first field with a problem (keyboard and screen reader users).
    focusFirstInvalidField(reportError, milestoneError) {
        let selector = null;
        if (reportError) {
            selector = 'lightning-textarea[data-id="reportIds"]';
        } else if (milestoneError) {
            selector = 'lightning-input[data-id="milestoneKeys"]';
        } else if (this.ownerError) {
            selector = 'lightning-record-picker[data-id="reportOwner"]';
        }
        const field = selector ? this.template.querySelector(selector) : null;
        if (field && typeof field.focus === 'function') {
            field.focus();
        }
    }

    handleMilestoneKeysChange(event) {
        this.milestoneKeysText = event.target.value;
        this.setFieldError('lightning-input[data-id="milestoneKeys"]', '');
    }

    handleByReportDryRunChange(event) {
        this.byReportDryRun = event.target.checked;
    }

    async handleImportByReport() {
        // Validate on submit: every field that has input is checked; the first invalid field gets the focus and nothing is sent.
        const reportError = this.validateReportIdsField();
        const milestoneError = this.validateMilestoneField();
        if (reportError || milestoneError || this.ownerError) {
            this.focusFirstInvalidField(reportError, milestoneError);
            return;
        }
        if (!this.hasByReportFilter) {
            return;
        }
        // A dry run is only possible while the setting Show Dry Run is on; otherwise the import is always real.
        const dryRun = this.showDryRun && this.byReportDryRun;
        const scope = this.hasReportIds
            ? 'the listed Emburse reports, whatever their submit date'
            : `the reports submitted in the last ${this.settings ? this.settings.lookbackDays : ''} days that match the filters`;
        const confirmed = await LightningConfirm.open({
            message: dryRun
                ? `Start a dry run for ${scope}? Nothing is written to Certinia.`
                : `Import ${scope} now? Their expenses with the status ${this.statusText} will be written to Certinia.`,
            label: dryRun ? 'Confirm dry run' : 'Confirm import',
            variant: 'header',
            theme: dryRun ? 'info' : 'warning'
        });
        if (!confirmed) {
            return;
        }
        await this.launch(
            () =>
                startRunByReportIds({
                    reportIdsText: this.hasReportIds ? this.reportIdsText : '',
                    employeeIds: this.ownerEmployeeId,
                    projectKeys: '',
                    milestoneKeys: SHOW_MILESTONE_FILTER ? this.milestoneKeysText : '',
                    dryRun
                }),
            dryRun
        );
    }

    setFieldError(selector, message) {
        const input = this.template.querySelector(selector);
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity(message);
            if (typeof input.reportValidity === 'function') {
                input.reportValidity();
            }
        }
    }

    // ---------------------------------------------------------------- launching and polling

    async launch(apexCall, dryRun) {
        this.isBusy = true;
        try {
            const run = await apexCall();
            this.applyRun(run);
            this.activeTab = 'status';
            this.dispatchEvent(
                new ShowToastEvent({
                    title: dryRun ? 'Dry run queued' : 'Import queued',
                    message: `Import ${run.name} was queued. The status refreshes automatically.`,
                    variant: 'success'
                })
            );
            this.startPolling();
            this.loadSettings(false);
        } catch (error) {
            this.showError('The import was not started', error);
        } finally {
            this.isBusy = false;
        }
    }

    applyRun(run) {
        this.currentRun = run;
        this.exceptionRows = parseExceptions(run ? run.exceptionsJson : undefined).map((row) => ({
            ...row,
            meaning: reasonMeaning(row.reason)
        }));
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
            this.applyRun(run);
        } catch (error) {
            this.showError('The status refresh stopped', error);
            return;
        }
        if (this.isCurrentRunFinal) {
            this.loadSettings(false);
            this.loadLastRunSummary();
        } else {
            this.startPolling();
        }
    }

    async handleRefreshStatus() {
        if (!this.currentRun) {
            return;
        }
        try {
            this.applyRun(await getRun({ recordId: this.currentRun.recordId }));
            this.startPolling();
        } catch (error) {
            this.showError('Could not refresh the status', error);
        }
    }

    // ---------------------------------------------------------------- navigation and history

    async handleViewLastRun() {
        if (!this.lastRun) {
            return;
        }
        try {
            this.applyRun(await getRun({ recordId: this.lastRun.recordId }));
            this.activeTab = 'status';
            this.startPolling();
        } catch (error) {
            this.showError('Could not load the import', error);
        }
    }

    handleOpenRunRecord() {
        this.navigateToRun(this.currentRun ? this.currentRun.recordId : undefined);
    }

    handleOpenActiveRun() {
        this.navigateToRun(this.settings ? this.settings.activeRunRecordId : undefined);
    }

    navigateToRun(recordId) {
        if (!recordId) {
            return;
        }
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId, objectApiName: 'Emburse_Import_Run__c', actionName: 'view' }
        });
    }

    handleRefreshHistory() {
        return this.loadHistory();
    }

    async handleHistoryRowAction(event) {
        if (event.detail.action.name !== 'view') {
            return;
        }
        try {
            this.applyRun(await getRun({ recordId: event.detail.row.recordId }));
            this.activeTab = 'status';
            this.startPolling();
        } catch (error) {
            this.showError('Could not load the import', error);
        }
    }

    // ---------------------------------------------------------------- admin

    handleAdminTimeChange(event) {
        const value = event.target.value;
        if (!value) {
            return;
        }
        const [hour, minute] = String(value).split(':');
        this.adminHour = Number(hour);
        this.adminMinute = Number(minute);
    }

    handleDayToggle(event) {
        const code = event.target.dataset.day;
        const selected = new Set(this.adminDays);
        if (event.target.checked) {
            selected.add(code);
        } else {
            selected.delete(code);
        }
        this.adminDays = DAY_CODES.filter((day) => selected.has(day));
    }

    handleWeekdays() {
        this.adminDays = DAY_CODES.slice(0, 5);
    }

    handleEveryDay() {
        this.adminDays = [...DAY_CODES];
    }

    handleAdminEnabledChange(event) {
        this.adminEnabled = event.target.checked;
    }

    async handleReschedule() {
        this.isBusy = true;
        try {
            this.settings = await rescheduleJob({
                hour: Number(this.adminHour),
                minute: Number(this.adminMinute),
                days: this.adminDays.join(','),
                enabled: this.adminEnabled
            });
            this.formValues = {
                hour: Number(this.adminHour),
                minute: Number(this.adminMinute),
                days: DAY_CODES.filter((code) => this.adminDays.includes(code)).join(','),
                enabled: !!this.adminEnabled
            };
            this.dispatchEvent(
                new ShowToastEvent({
                    title: this.adminEnabled ? 'Schedule saved' : 'Schedule switched off',
                    message: this.jobStateText,
                    variant: 'success'
                })
            );
        } catch (error) {
            this.showError('The schedule was not changed', error);
        } finally {
            this.isBusy = false;
        }
    }

    // ---------------------------------------------------------------- toast

    showError(title, error) {
        this.dispatchEvent(new ShowToastEvent({ title, message: reduceError(error), variant: 'error', mode: 'sticky' }));
    }
}
