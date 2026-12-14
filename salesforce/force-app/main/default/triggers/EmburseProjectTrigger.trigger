/** CRTN-265/246: change-driven allocation sync. One line only; the logic is in EmburseProjectTriggerHandler (kill switch Event_Sync_Enabled__c, default off). */
trigger EmburseProjectTrigger on pse__Proj__c (after update) {
    new EmburseProjectTriggerHandler().run();
}
