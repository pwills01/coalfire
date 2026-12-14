/** CRTN-265/246: change-driven allocation sync. One line only; the logic is in EmburseMilestoneTriggerHandler (kill switch Event_Sync_Enabled__c, default off). */
trigger EmburseMilestoneTrigger on pse__Milestone__c (after insert, after update) {
    new EmburseMilestoneTriggerHandler().run();
}
