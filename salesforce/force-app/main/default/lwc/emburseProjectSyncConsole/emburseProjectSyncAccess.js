// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
// Custom permission reads live in their own module so a Jest test can replace them per scenario.
import hasRunPermission from '@salesforce/customPermission/Emburse_Project_Sync_Run';
import hasAdminPermission from '@salesforce/customPermission/Emburse_Project_Sync_Admin';

export function canRunProjectSync() {
    return !!hasRunPermission;
}

export function canAdminProjectSync() {
    return !!hasAdminPermission;
}
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync
