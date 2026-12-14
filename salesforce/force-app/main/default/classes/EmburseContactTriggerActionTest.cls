/**
 * Tests of EmburseContactTriggerAction (CRTN-265/246), the Contact hook in the org's AbstractTriggerContext framework.
 * Needs the framework in the org (see package-milestone-sync-contact-hook.xml). Contacts are built in memory.
 */
@IsTest
private with sharing class EmburseContactTriggerActionTest {

    private static void switchEventSync(Boolean on) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
        settings.eventSyncEnabled = on;
        EmburseProjectSyncService.settingsOverride = settings;
    }

    private static Id fakeContactId() {
        return (Id) (Contact.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
    }

    private static Contact resource(String email) {
        return new Contact(Id = fakeContactId(), LastName = 'Test', Email = email, pse__Is_Resource__c = true);
    }

    private static void callAfterUpdate(Contact before, Contact after) {
        new EmburseContactTriggerAction().afterUpdate(
            new List<SObject>{ after }, new List<SObject>{ before },
            new Map<Id, SObject>{ after.Id => after }, new Map<Id, SObject>{ before.Id => before }
        );
    }

    @IsTest
    static void shouldQueueJob_WhenResourceEmailChangesAndSwitchIsOn() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();

        Test.startTest();
        callAfterUpdate(resource('a@example.com'), resource('b@example.com'));
        Assert.areEqual(1, Limits.getQueueableJobs(), 'A changed resource queues the job');
        Test.stopTest();
    }

    @IsTest
    static void shouldQueueNoJob_WhenSwitchIsOff() {
        switchEventSync(false);
        EmburseEventSyncService.resetJobGuard();

        Test.startTest();
        callAfterUpdate(resource('a@example.com'), resource('b@example.com'));
        Assert.areEqual(0, Limits.getQueueableJobs(), 'The switch is off');
        Test.stopTest();
    }

    @IsTest
    static void shouldQueueNoJob_WhenActionIsBypassed() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        EmburseTriggerHandler.bypass(EmburseContactTriggerAction.NAME);

        Test.startTest();
        callAfterUpdate(resource('a@example.com'), resource('b@example.com'));
        Assert.areEqual(0, Limits.getQueueableJobs(), 'A bypassed action does nothing');
        Test.stopTest();
    }

    @IsTest
    static void shouldQueueNoJob_WhenWatchedFieldsAreEqual() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();

        Test.startTest();
        callAfterUpdate(resource('a@example.com'), resource('a@example.com'));
        Assert.areEqual(0, Limits.getQueueableJobs(), 'Nothing changed');
        Test.stopTest();
    }
}
