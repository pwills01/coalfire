/**
 * Tests of EmburseEventSyncService and EmburseEventSyncSelector (CRTN-265/246): change detection on in-memory records (no DML),
 * the kill switch and bypass, the once-per-transaction guard, bulk (251 records), the revenue filter and the id cap.
 * Assignments and Contacts are built in memory: their PSA rules make a DML fixture heavy, and the logic does not need it.
 */
@IsTest
private with sharing class EmburseEventSyncServiceTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.createUsers();
    }

    private static void switchEventSync(Boolean enabled) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
        settings.eventSyncEnabled = enabled;
        EmburseProjectSyncService.settingsOverride = settings;
    }

    /** A well-formed 15 character id of the given type that does not exist. */
    private static Id fakeId(Schema.SObjectType type, Integer index) {
        return (Id) (type.getDescribe().getKeyPrefix() + String.valueOf(index).leftPad(12, '0'));
    }

    private static Map<Id, SObject> byId(SObject record) {
        return new Map<Id, SObject>{ record.Id => record };
    }

    private static List<pse__Milestone__c> oneMilestone() {
        return new List<pse__Milestone__c>{ new pse__Milestone__c(Id = fakeId(pse__Milestone__c.SObjectType, 1), Name = 'A') };
    }

    // ---------------------------------------------------------------- change detection

    @IsTest
    static void shouldFlagMilestone_WhenMappedFieldChanged() {
        Id milestoneId = fakeId(pse__Milestone__c.SObjectType, 1);
        pse__Milestone__c before = new pse__Milestone__c(Id = milestoneId, Name = 'A Revenue Milestone');
        pse__Milestone__c after = new pse__Milestone__c(Id = milestoneId, Name = 'B Revenue Milestone');

        Set<Id> changed = EmburseEventSyncService.changedIds(
            new List<SObject>{ after }, byId(before), EmburseEventSyncService.MILESTONE_FIELDS
        );

        Assert.areEqual(new Set<Id>{ milestoneId }, changed, 'A renamed milestone is flagged');
    }

    @IsTest
    static void shouldNotFlagMilestone_WhenOnlyTrackingFieldChanged() {
        Id milestoneId = fakeId(pse__Milestone__c.SObjectType, 1);
        pse__Milestone__c before = new pse__Milestone__c(Id = milestoneId, Name = 'A Revenue Milestone', Emburse_Allocation_Sync_Message__c = 'old');
        pse__Milestone__c after = new pse__Milestone__c(Id = milestoneId, Name = 'A Revenue Milestone', Emburse_Allocation_Sync_Message__c = 'new');

        Set<Id> changed = EmburseEventSyncService.changedIds(
            new List<SObject>{ after }, byId(before), EmburseEventSyncService.MILESTONE_FIELDS
        );

        Assert.isTrue(changed.isEmpty(), 'The sync writes its own tracking fields; that must not start another sync');
    }

    @IsTest
    static void shouldFlagEveryRecord_WhenThereIsNoOldMap() {
        List<pse__Milestone__c> inserted = new List<pse__Milestone__c>{
            new pse__Milestone__c(Id = fakeId(pse__Milestone__c.SObjectType, 1), Name = 'A'),
            new pse__Milestone__c(Id = fakeId(pse__Milestone__c.SObjectType, 2), Name = 'B')
        };

        Set<Id> changed = EmburseEventSyncService.changedIds(inserted, null, EmburseEventSyncService.MILESTONE_FIELDS);

        Assert.areEqual(2, changed.size(), 'On insert every record counts');
    }

    @IsTest
    static void shouldNotFlagRecord_WhenWatchedFieldsAreEqual() {
        Id projectId = fakeId(pse__Proj__c.SObjectType, 1);
        pse__Proj__c before = new pse__Proj__c(Id = projectId, Name = 'P');
        pse__Proj__c after = new pse__Proj__c(Id = projectId, Name = 'P');

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.projectEvents(
            new List<pse__Proj__c>{ after }, new Map<Id, pse__Proj__c>{ projectId => before }
        );

        Assert.isTrue(events.isEmpty(), 'No watched field differs');
    }

    @IsTest
    static void shouldFlagProject_WhenAccountChanged() {
        Id projectId = fakeId(pse__Proj__c.SObjectType, 1);
        pse__Proj__c before = new pse__Proj__c(Id = projectId, Name = 'P', pse__Account__c = fakeId(Account.SObjectType, 1));
        pse__Proj__c after = new pse__Proj__c(Id = projectId, Name = 'P', pse__Account__c = fakeId(Account.SObjectType, 2));

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.projectEvents(
            new List<pse__Proj__c>{ after }, new Map<Id, pse__Proj__c>{ projectId => before }
        );

        Assert.areEqual(new Set<Id>{ projectId }, events.projectIds, 'The customer account changed');
    }

    @IsTest
    static void shouldCollectOldAndNewMilestone_WhenAssignmentMoves() {
        Id assignmentId = fakeId(pse__Assignment__c.SObjectType, 1);
        Id oldMilestone = fakeId(pse__Milestone__c.SObjectType, 1);
        Id newMilestone = fakeId(pse__Milestone__c.SObjectType, 2);
        pse__Assignment__c before = new pse__Assignment__c(Id = assignmentId, pse__Milestone__c = oldMilestone);
        pse__Assignment__c after = new pse__Assignment__c(Id = assignmentId, pse__Milestone__c = newMilestone);

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.assignmentEvents(
            new List<pse__Assignment__c>{ after }, new Map<Id, pse__Assignment__c>{ assignmentId => before }
        );

        Assert.areEqual(new Set<Id>{ oldMilestone, newMilestone }, events.milestoneIds, 'Both milestones are affected');
    }

    @IsTest
    static void shouldCollectNothing_WhenAssignmentHasNoMilestone() {
        pse__Assignment__c inserted = new pse__Assignment__c(Id = fakeId(pse__Assignment__c.SObjectType, 1));

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.assignmentEvents(
            new List<pse__Assignment__c>{ inserted }, null
        );

        Assert.isTrue(events.isEmpty(), 'An assignment without a milestone has nothing to sync');
    }

    @IsTest
    static void shouldCollectMilestone_WhenAssignmentIsDeleted() {
        Id milestoneId = fakeId(pse__Milestone__c.SObjectType, 1);
        pse__Assignment__c deleted = new pse__Assignment__c(Id = fakeId(pse__Assignment__c.SObjectType, 1), pse__Milestone__c = milestoneId);

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.assignmentDeleteEvents(new List<pse__Assignment__c>{ deleted });

        Assert.areEqual(new Set<Id>{ milestoneId }, events.milestoneIds, 'The milestone of the deleted assignment is affected');
    }

    @IsTest
    static void shouldFlagResourceContact_WhenEmailChanged() {
        Id contactId = fakeId(Contact.SObjectType, 1);
        Contact before = new Contact(Id = contactId, LastName = 'Test', Email = 'a@example.com', pse__Is_Resource__c = true);
        Contact after = new Contact(Id = contactId, LastName = 'Test', Email = 'b@example.com', pse__Is_Resource__c = true);

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.contactEvents(
            new List<Contact>{ after }, new Map<Id, Contact>{ contactId => before }
        );

        Assert.areEqual(new Set<Id>{ contactId }, events.contactIds, 'A resource whose e-mail changed is flagged');
    }

    @IsTest
    static void shouldIgnoreContact_WhenNotAResource() {
        Id contactId = fakeId(Contact.SObjectType, 1);
        Contact before = new Contact(Id = contactId, LastName = 'Test', Email = 'a@example.com', pse__Is_Resource__c = false);
        Contact after = new Contact(Id = contactId, LastName = 'Test', Email = 'b@example.com', pse__Is_Resource__c = false);

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.contactEvents(
            new List<Contact>{ after }, new Map<Id, Contact>{ contactId => before }
        );

        Assert.isTrue(events.isEmpty(), 'Only resources are sent to Emburse');
    }

    @IsTest
    static void shouldFlagUser_WhenEmployeeIdChanged() {
        Id userId = fakeId(User.SObjectType, 1);
        User before = new User(Id = userId, EE_ID__c = '1001');
        User after = new User(Id = userId, EE_ID__c = '1002');

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.userEvents(
            new List<User>{ after }, new Map<Id, User>{ userId => before }
        );

        Assert.areEqual(new Set<Id>{ userId }, events.userIds, 'The Paylocity id changed');
    }

    @IsTest
    static void shouldIgnoreUser_WhenOtherFieldChanged() {
        Id userId = fakeId(User.SObjectType, 1);
        User before = new User(Id = userId, EE_ID__c = '1001', Title = 'Old');
        User after = new User(Id = userId, EE_ID__c = '1001', Title = 'New');

        EmburseEventSyncService.EventSet events = EmburseEventSyncService.userEvents(
            new List<User>{ after }, new Map<Id, User>{ userId => before }
        );

        Assert.isTrue(events.isEmpty(), 'Only EE_ID__c matters');
    }

    // ---------------------------------------------------------------- kill switch, bypass, guards

    @IsTest
    static void shouldNotQueueJob_WhenSwitchIsOff() {
        switchEventSync(false);
        EmburseEventSyncService.resetJobGuard();

        Test.startTest();
        Boolean queued = EmburseEventSyncService.onMilestonesSaved(oneMilestone(), null);
        Assert.areEqual(0, Limits.getQueueableJobs(), 'Nothing is queued while the switch is off');
        Test.stopTest();

        Assert.isFalse(queued, 'The hook reports that it did nothing');
    }

    @IsTest
    static void shouldNotQueueJob_WhenNoOverrideAndDeliveredDefault() {
        // No override: the real Default record is read; Event_Sync_Enabled__c is false there.
        EmburseEventSyncService.resetJobGuard();

        Boolean queued = EmburseEventSyncService.onMilestonesSaved(oneMilestone(), null);

        Assert.isFalse(queued, 'The delivered default is off');
    }

    @IsTest
    static void shouldNotQueueJob_WhenBypassed() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        EmburseTriggerHandler.bypass(EmburseEventSyncService.BYPASS_ALL);

        Boolean queued = EmburseEventSyncService.onMilestonesSaved(oneMilestone(), null);

        Assert.isFalse(queued, 'The bypass wins over the switch');
        Assert.areEqual(0, Limits.getQueueableJobs(), 'Nothing is queued');
    }

    @IsTest
    static void shouldQueueOneJob_WhenSwitchIsOnAndMilestoneChanged() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();

        Test.startTest();
        Boolean queued = EmburseEventSyncService.onMilestonesSaved(oneMilestone(), null);
        Assert.areEqual(1, Limits.getQueueableJobs(), 'One job is queued');
        Test.stopTest();

        Assert.isTrue(queued, 'The hook reports the job');
    }

    @IsTest
    static void shouldNotQueueJob_WhenNothingChanged() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        Id milestoneId = fakeId(pse__Milestone__c.SObjectType, 1);
        pse__Milestone__c before = new pse__Milestone__c(Id = milestoneId, Name = 'A');
        pse__Milestone__c after = new pse__Milestone__c(Id = milestoneId, Name = 'A');

        Boolean queued = EmburseEventSyncService.onMilestonesSaved(
            new List<pse__Milestone__c>{ after }, new Map<Id, pse__Milestone__c>{ milestoneId => before }
        );

        Assert.isFalse(queued, 'No change, no job');
    }

    @IsTest
    static void shouldQueueOnlyOneJob_WhenCalledTwiceInOneTransaction() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        List<pse__Milestone__c> second = new List<pse__Milestone__c>{ new pse__Milestone__c(Id = fakeId(pse__Milestone__c.SObjectType, 2), Name = 'B') };

        Test.startTest();
        Boolean firstQueued = EmburseEventSyncService.onMilestonesSaved(oneMilestone(), null);
        Boolean secondQueued = EmburseEventSyncService.onMilestonesSaved(second, null);
        Assert.areEqual(1, Limits.getQueueableJobs(), 'Only one job per transaction');
        Test.stopTest();

        Assert.isTrue(firstQueued, 'The first call queues the job');
        Assert.isFalse(secondQueued, 'The second call leaves its change to the daily run');
    }

    @IsTest
    static void shouldQueueOneJob_WhenMoreThan200MilestonesChange() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        List<pse__Milestone__c> inserted = new List<pse__Milestone__c>();
        for (Integer i = 1; i <= 251; i++) {
            inserted.add(new pse__Milestone__c(Id = fakeId(pse__Milestone__c.SObjectType, i), Name = 'Milestone ' + i));
        }

        Test.startTest();
        Boolean queued = EmburseEventSyncService.onMilestonesSaved(inserted, null);
        Assert.areEqual(1, Limits.getQueueableJobs(), 'One job for the whole batch');
        Test.stopTest();

        Assert.isTrue(queued, 'The batch is queued');
        Assert.areEqual(251, EmburseEventSyncService.milestoneEvents(inserted, null).milestoneIds.size(), 'Every record is collected');
    }

    // ---------------------------------------------------------------- resolving and the cap

    @IsTest
    static void shouldResolveOnlyRevenueMilestones_WhenProjectChanged() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            List<pse__Milestone__c> revenue = EmburseProjectSyncTestDataFactory.insertMilestones(project, 2);
            EmburseProjectSyncTestDataFactory.insertMilestonesNamed(project, 1, ' Other Milestone');
            EmburseEventSyncService.EventSet events = new EmburseEventSyncService.EventSet();
            events.projectIds.add(project.Id);

            Set<Id> resolved = EmburseEventSyncService.resolveMilestoneIds(events, 'Revenue Milestone', 201);

            Assert.areEqual(new Map<Id, pse__Milestone__c>(revenue).keySet(), resolved, 'Only the two revenue milestones');
        }
    }

    @IsTest
    static void shouldResolveEveryName_WhenSuffixIsBlank() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseProjectSyncTestDataFactory.insertMilestonesNamed(project, 1, ' Other Milestone');
            EmburseEventSyncService.EventSet events = new EmburseEventSyncService.EventSet();
            events.projectIds.add(project.Id);

            Set<Id> resolved = EmburseEventSyncService.resolveMilestoneIds(events, null, 201);

            Assert.areEqual(2, resolved.size(), 'No suffix rule: every milestone of the project');
        }
    }

    @IsTest
    static void shouldResolveNothing_WhenRecordsHaveNoMilestones() {
        EmburseEventSyncService.EventSet events = new EmburseEventSyncService.EventSet();
        events.contactIds.add(fakeId(Contact.SObjectType, 1));
        events.userIds.add(fakeId(User.SObjectType, 1));
        events.milestoneIds.add(fakeId(pse__Milestone__c.SObjectType, 1));

        Set<Id> resolved = EmburseEventSyncService.resolveMilestoneIds(events, 'Revenue Milestone', 201);

        Assert.isTrue(resolved.isEmpty(), 'Unknown contacts, users and milestones resolve to nothing');
    }

    @IsTest
    static void shouldReturnEmpty_WhenEventSetIsEmpty() {
        Set<Id> resolved = EmburseEventSyncService.resolveMilestoneIds(new EmburseEventSyncService.EventSet(), 'Revenue Milestone', 201);

        Assert.isTrue(resolved.isEmpty(), 'Nothing collected, nothing resolved');
    }

    @IsTest
    static void shouldSortAndCutIds_WhenOverTheMaximum() {
        Set<Id> ids = new Set<Id>();
        for (Integer i = 5; i >= 1; i--) {
            ids.add(fakeId(pse__Milestone__c.SObjectType, i));
        }

        List<Id> limited = EmburseEventSyncService.limitIds(ids, 3);

        Assert.areEqual(3, limited.size(), 'Cut to the maximum');
        Assert.areEqual(fakeId(pse__Milestone__c.SObjectType, 1), limited[0], 'Stable order, lowest first');
        Assert.areEqual(fakeId(pse__Milestone__c.SObjectType, 3), limited[2], 'The rest is left for the daily run');
    }

    @IsTest
    static void shouldKeepAllIds_WhenUnderTheMaximum() {
        Set<Id> ids = new Set<Id>{ fakeId(pse__Milestone__c.SObjectType, 1), fakeId(pse__Milestone__c.SObjectType, 2) };

        Assert.areEqual(2, EmburseEventSyncService.limitIds(ids, 200).size(), 'Nothing is cut');
        Assert.areEqual(0, EmburseEventSyncService.limitIds(null, 200).size(), 'Null gives an empty list');
    }

    @IsTest
    static void shouldEscapeWildcards_WhenBuildingNamePattern() {
        Assert.areEqual('%', EmburseEventSyncSelector.namePattern(null), 'No suffix matches every name');
        Assert.areEqual('%Revenue Milestone', EmburseEventSyncSelector.namePattern('Revenue Milestone'), 'Plain suffix');
        Assert.areEqual('%a\\%b\\_c', EmburseEventSyncSelector.namePattern('a%b_c'), 'LIKE wildcards in the suffix are escaped');
    }
}
