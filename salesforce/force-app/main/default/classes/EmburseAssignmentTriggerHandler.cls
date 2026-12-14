/**
 * Routes the pse__Assignment__c trigger to the change-driven sync (CRTN-265/246): an Assignment that is added, removed, or changes status, resource or milestone.
 * Logic is in EmburseEventSyncService; this class only passes the trigger collections.
 */
public inherited sharing class EmburseAssignmentTriggerHandler extends EmburseTriggerHandler {

    /** Name used by EmburseTriggerHandler.bypass. */
    public static final String NAME = 'EmburseAssignmentTriggerHandler';

    protected override String handlerName() {
        return NAME;
    }

    protected override void afterInsert() {
        EmburseEventSyncService.onAssignmentsSaved((List<pse__Assignment__c>) Trigger.new, null);
    }

    protected override void afterUpdate() {
        EmburseEventSyncService.onAssignmentsSaved((List<pse__Assignment__c>) Trigger.new, (Map<Id, pse__Assignment__c>) Trigger.oldMap);
    }

    protected override void afterDelete() {
        EmburseEventSyncService.onAssignmentsDeleted((List<pse__Assignment__c>) Trigger.old);
    }
}
