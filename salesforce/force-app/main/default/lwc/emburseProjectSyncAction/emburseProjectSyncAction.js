// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import hasRunPermission from '@salesforce/customPermission/Emburse_Project_Sync_Run';
import hasAdminPermission from '@salesforce/customPermission/Emburse_Project_Sync_Admin';
import getSettings from '@salesforce/apex/EmburseProjectSyncController.getSettings';
import startSyncForMilestone from '@salesforce/apex/EmburseProjectSyncController.startSyncForMilestone';

/** API name of the tab that hosts the console. */
const CONSOLE_TAB = 'Emburse_Import_Console';

/** Readable message of an Apex or JavaScript error. */
function reduceError(error) {
    if (error && error.body && typeof error.body.message === 'string') {
        return error.body.message;
    }
    return (error && error.message) || 'The request could not be completed. Contact your administrator.';
}

/**
 * Record page quick action "Sync to Emburse" for the Certinia milestone (CRTN-265/246).
 * Headless action: the platform calls invoke(). It asks for a confirmation, then syncs this milestone's allocation to
 * Emburse. Whether it is a dry run follows the Emburse Project Sync Setting (Default Dry Run), read on the server.
 * Only users with the custom permission Emburse_Project_Sync_Run (or the admin one) can use it; Apex checks the same.
 */
export default class EmburseProjectSyncAction extends NavigationMixin(LightningElement) {
    @api recordId;

    @api
    async invoke() {
        if (!hasRunPermission && !hasAdminPermission) {
            this.toast('Not allowed', 'You do not have permission to sync projects to Emburse.', 'error');
            return;
        }
        let dryRun = true;
        try {
            const settings = await getSettings();
            dryRun = !settings || settings.defaultDryRun !== false;
        } catch (error) {
            // The confirmation still works with the dry run wording; Apex decides what really happens.
        }
        const confirmed = await LightningConfirm.open({
            message: dryRun
                ? 'Start a dry run for this milestone? Emburse is read and the result is reported, nothing is sent to Emburse.'
                : 'Send the allocation of this milestone to Emburse now? If it is already in Emburse and unchanged, nothing changes.',
            label: dryRun ? 'Dry run for Emburse' : 'Sync to Emburse',
            variant: 'header',
            theme: dryRun ? 'info' : 'warning'
        });
        if (!confirmed) {
            return;
        }
        try {
            const run = await startSyncForMilestone({ milestoneId: this.recordId });
            await this.toastQueued(run);
        } catch (error) {
            this.toast('The sync was not started', reduceError(error), 'error', 'sticky');
        }
    }

    /** Success toast with a link to the Emburse Import Console; plain wording if the link cannot be built. */
    async toastQueued(run) {
        const title = run.dryRun ? 'Dry run queued' : 'Sync queued';
        let url;
        try {
            url = await this[NavigationMixin.GenerateUrl]({
                type: 'standard__navItemPage',
                attributes: { apiName: CONSOLE_TAB },
                state: { c__syncRun: run.recordId }
            });
        } catch (error) {
            url = undefined;
        }
        if (!url) {
            this.toast(title, `${run.name} was queued. Follow it on the Project Sync tab of the Emburse Import Console.`, 'success');
            return;
        }
        this.dispatchEvent(
            new ShowToastEvent({
                title,
                message: `${run.name} was queued. Follow it on the Project Sync tab of {0}.`,
                messageData: [{ url, label: 'Emburse Import Console' }],
                variant: 'success',
                mode: 'dismissable'
            })
        );
    }

    toast(title, message, variant, mode) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant, mode: mode || 'dismissable' }));
    }
}
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync
