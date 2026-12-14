/**
 * Routes the User trigger to the change-driven sync (CRTN-265/246): a User whose Paylocity employee id (EE_ID__c) changed.
 * Logic is in EmburseEventSyncService; this class only passes the trigger collections.
 */
public inherited sharing class EmburseUserTriggerHandler extends EmburseTriggerHandler {

    /** Name used by EmburseTriggerHandler.bypass. */
    public static final String NAME = 'EmburseUserTriggerHandler';

    protected override String handlerName() {
        return NAME;
    }

    protected override void afterUpdate() {
        EmburseEventSyncService.onUsersUpdated((List<User>) Trigger.new, (Map<Id, User>) Trigger.oldMap);
    }
}
