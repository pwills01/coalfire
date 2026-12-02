import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import hasRunPermission from '@salesforce/customPermission/Emburse_Import_Run';
import getSettings from '@salesforce/apex/EmburseImportController.getSettings';
import startRunForExpenseReport from '@salesforce/apex/EmburseImportController.startRunForExpenseReport';

/** Readable message of an Apex or JavaScript error. */
function reduceError(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'The request could not be completed. Contact your administrator.';
}

/** Readable list of the statuses typed in the setting, for example "Approved, Paid"; Approved when blank. */
function statusListText(csv) {
    const parts = String(csv || '')
        .split(',')
        .map((part) => part.trim())
        .filter((part) => part.length > 0);
    return parts.length > 0 ? parts.join(', ') : 'Approved';
}

/**
 * Record page quick action "Import from Emburse" for the Certinia expense report (CRTN-234/245).
 * Headless action: the platform calls invoke(). It asks for a confirmation, then imports every expense of the
 * Emburse report this Certinia report came from (the Emburse report id is read on the server). The expense
 * statuses that are imported come from the Emburse Import Setting (Manual Line Statuses).
 * Only users with the custom permission Emburse_Import_Run can use it; Apex checks the same permission.
 */
/** API name of the tab that hosts the console. */
const CONSOLE_TAB = 'Emburse_Import_Console';

export default class EmburseImportReportAction extends NavigationMixin(LightningElement) {
    @api recordId;

    @api
    async invoke() {
        if (!hasRunPermission) {
            this.toast('Not allowed', 'You do not have permission to use the Emburse import.', 'error');
            return;
        }
        let statusText = 'Approved';
        try {
            const settings = await getSettings();
            statusText = statusListText(settings ? settings.manualLineStatuses : '');
        } catch (error) {
            // The confirmation still works with the default wording; Apex re-checks everything.
        }
        const confirmed = await LightningConfirm.open({
            message: `Import the expenses of this report from Emburse again? All its expenses with the status ${statusText} are written to Certinia. Expenses that are already in Certinia are not created twice.`,
            label: 'Import Expenses from Emburse',
            variant: 'header',
            theme: 'warning'
        });
        if (!confirmed) {
            return;
        }
        try {
            const run = await startRunForExpenseReport({ expenseReportId: this.recordId });
            await this.toastQueued(run.name);
        } catch (error) {
            this.toast('The import was not started', reduceError(error), 'error', 'sticky');
        }
    }

    /** Success toast with a link to the Status tab of the Expense Import Console; plain wording if the link cannot be built. */
    async toastQueued(runName) {
        let url;
        try {
            url = await this[NavigationMixin.GenerateUrl]({
                type: 'standard__navItemPage',
                attributes: { apiName: CONSOLE_TAB },
                state: { c__tab: 'status' }
            });
        } catch (error) {
            url = undefined;
        }
        if (!url) {
            this.toast('Import queued', `Import ${runName} was queued. Follow it in the Expense Import Console tab.`, 'success');
            return;
        }
        this.dispatchEvent(
            new ShowToastEvent({
                title: 'Import queued',
                message: `Import ${runName} was queued. Follow it in {0}.`,
                messageData: [{ url, label: 'Expense Import Console' }],
                variant: 'success',
                mode: 'dismissable'
            })
        );
    }

    toast(title, message, variant, mode) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant, mode: mode || 'dismissable' }));
    }
}
