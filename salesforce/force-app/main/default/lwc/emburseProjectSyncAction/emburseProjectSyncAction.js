// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import hasRunPermission from '@salesforce/customPermission/Emburse_Project_Sync_Run';
import hasAdminPermission from '@salesforce/customPermission/Emburse_Project_Sync_Admin';
import startSyncForMilestone from '@salesforce/apex/EmburseProjectSyncController.startSyncForMilestone';

/** API name of the tab that hosts the console. */
const CONSOLE_TAB = 'Emburse_Sync_Console';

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
 * Emburse (revenue milestones only). Whether it only checks or really sends is a backend setting, decided on the server.
 * Only users with the custom permission Emburse_Project_Sync_Run (or the admin one) can use it; Apex checks the same.
 */
export default class EmburseProjectSyncAction extends NavigationMixin(LightningElement) {
    @api recordId;

    @api
    async invoke() {
        if (!hasRunPermission && !hasAdminPermission) {
            this.toast('Not allowed', 'You do not have permission to sync milestones to Emburse.', 'error');
            return;
        }
        const confirmed = await LightningConfirm.open({
            message: 'Sync this revenue milestone to Emburse now? The approver and the people on its assignments are checked in Emburse first (created if missing), then the allocation is sent. If it is already in Emburse and unchanged, nothing changes.',
            label: 'Sync to Emburse',
            variant: 'header',
            theme: 'warning'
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

    /** Success toast with a link to the Emburse Sync Console; plain wording if the link cannot be built. */
    async toastQueued(run) {
        const title = 'Sync queued';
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
            this.toast(title, `${run.name} was queued. Follow it on the Allocation Sync tab of the Emburse Sync Console.`, 'success');
            return;
        }
        this.dispatchEvent(
            new ShowToastEvent({
                title,
                message: `${run.name} was queued. Follow it on the Allocation Sync tab of {0}.`,
                messageData: [{ url, label: 'Emburse Sync Console' }],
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
