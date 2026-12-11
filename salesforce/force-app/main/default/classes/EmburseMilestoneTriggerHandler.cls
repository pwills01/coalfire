/**
 * Routes the pse__Milestone__c trigger to the change-driven sync (CRTN-265/246): a saved Milestone whose watched fields changed (or a new one).
 * Logic is in EmburseEventSyncService; this class only passes the trigger collections.
 */
public inherited sharing class EmburseMilestoneTriggerHandler extends EmburseTriggerHandler {

    /** Name used by EmburseTriggerHandler.bypass. */
    public static final String NAME = 'EmburseMilestoneTriggerHandler';

    protected override String handlerName() {
        return NAME;
    }

    protected override void afterInsert() {
        EmburseEventSyncService.onMilestonesSaved((List<pse__Milestone__c>) Trigger.new, null);
    }

    protected override void afterUpdate() {
        EmburseEventSyncService.onMilestonesSaved((List<pse__Milestone__c>) Trigger.new, (Map<Id, pse__Milestone__c>) Trigger.oldMap);
    }
}
