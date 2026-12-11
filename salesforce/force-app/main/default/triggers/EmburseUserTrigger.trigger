/** CRTN-265/246: change-driven allocation sync. One line only; the logic is in EmburseUserTriggerHandler (kill switch Event_Sync_Enabled__c, default off). */
trigger EmburseUserTrigger on User (after update) {
    new EmburseUserTriggerHandler().run();
}
