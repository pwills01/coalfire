/**
 * Contact hook of the change-driven sync (CRTN-265/246), attached to the org's existing ContactTrigger framework
 * (AbstractTriggerContext and the TriggerController__mdt registry). It does NOT add a second trigger on Contact.
 *
 * Registered by the TriggerController__mdt record EmburseContactTriggerActionAU (After, Update), delivered INACTIVE.
 * The logic is in EmburseEventSyncService.onContactsUpdated, which does nothing while Event_Sync_Enabled__c is false.
 * To switch the hook on: activate that registry record AND turn on Event_Sync_Enabled__c.
 *
 * Deploy note: this class and the registry record need the framework (AbstractTriggerContext, TriggerController__mdt), which
 * is in the org but not in this repository. Confirm the framework exists in the target org before deploying them (see the
 * separate manifest package-milestone-sync-contact-hook.xml). The order in which the registered classes run is not defined by
 * the framework, so this class must not depend on the other Contact handler (ContactTriggerHandler).
 */
global with sharing class EmburseContactTriggerAction extends AbstractTriggerContext {

    /** Name used by EmburseTriggerHandler.bypass. */
    public static final String NAME = 'EmburseContactTriggerAction';

    global override void afterUpdate(
        List<sObject> newList, List<sObject> oldList, Map<Id, sObject> newMap, Map<Id, sObject> oldMap
    ) {
        if (EmburseTriggerHandler.isBypassed(NAME)) {
            return;
        }
        EmburseEventSyncService.onContactsUpdated((List<Contact>) newList, (Map<Id, Contact>) oldMap);
    }
}
