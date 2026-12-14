/** CRTN-265/246: change-driven allocation sync. One line only; the logic is in EmburseAssignmentTriggerHandler (kill switch Event_Sync_Enabled__c, default off). */
trigger EmburseAssignmentTrigger on pse__Assignment__c (after insert, after update, after delete) {
    new EmburseAssignmentTriggerHandler().run();
}
