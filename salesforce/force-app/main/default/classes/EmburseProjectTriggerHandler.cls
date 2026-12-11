/**
 * Routes the pse__Proj__c trigger to the change-driven sync (CRTN-265/246): a Project whose watched fields changed.
 * Logic is in EmburseEventSyncService; this class only passes the trigger collections.
 */
public inherited sharing class EmburseProjectTriggerHandler extends EmburseTriggerHandler {

    /** Name used by EmburseTriggerHandler.bypass. */
    public static final String NAME = 'EmburseProjectTriggerHandler';

    protected override String handlerName() {
        return NAME;
    }

    protected override void afterUpdate() {
        EmburseEventSyncService.onProjectsUpdated((List<pse__Proj__c>) Trigger.new, (Map<Id, pse__Proj__c>) Trigger.oldMap);
    }
}
