/**
 * End-to-end tests of the Emburse event triggers with real DML (CRTN-265/246): Milestone, Project and User. Assignment and
 * Contact are covered in EmburseEventSyncServiceTest on in-memory records (their PSA rules make a DML fixture heavy).
 * A queueable started from a queueable does not run in a test, so no callout mock is needed for the run itself.
 */
@IsTest
private with sharing class EmburseEventTriggersTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.createUsers();
    }

    private static void switchEventSync(Boolean on) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
        settings.eventSyncEnabled = on;
        EmburseProjectSyncService.settingsOverride = settings;
    }

    private static Integer eventRunCount() {
        return [SELECT COUNT() FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'EVENT'];
    }

    @IsTest
    static void shouldStartEventRun_WhenMilestoneNameIsUpdated() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            Test.startTest();
            milestones[0].Name = 'EPS Renamed Revenue Milestone';
            update milestones;
            Test.stopTest();

            Assert.areEqual(1, eventRunCount(), 'A renamed revenue milestone starts one EVENT run');
        }
    }

    @IsTest
    static void shouldStartNoRun_WhenSwitchIsOff() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(false);

            Test.startTest();
            milestones[0].Name = 'EPS Renamed Revenue Milestone';
            update milestones;
            Test.stopTest();

            Assert.areEqual(0, eventRunCount(), 'The delivered default does nothing');
        }
    }

    @IsTest
    static void shouldStartNoRun_WhenOnlyTrackingFieldIsUpdated() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            Test.startTest();
            milestones[0].Emburse_Allocation_Sync_Message__c = 'written by the sync';
            update milestones;
            Test.stopTest();

            Assert.areEqual(0, eventRunCount(), 'The sync writing its own fields must not start another sync');
        }
    }

    @IsTest
    static void shouldStartNoRun_WhenHandlerIsBypassed() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);
            EmburseTriggerHandler.bypass(EmburseMilestoneTriggerHandler.NAME);

            Test.startTest();
            milestones[0].Name = 'EPS Renamed Revenue Milestone';
            update milestones;
            Test.stopTest();

            Assert.areEqual(0, eventRunCount(), 'A bypassed handler does nothing');
        }
    }

    @IsTest
    static void shouldStartOneRunWithCap_WhenMoreThan200MilestonesAreInserted() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            Test.startTest();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 201);
            Test.stopTest();

            List<Emburse_Project_Sync_Run__c> runs = [
                SELECT Id, (SELECT Id FROM Items__r) FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'EVENT'
            ];
            Assert.areEqual(1, runs.size(), 'One run for the whole batch');
            Assert.areEqual(EmburseProjectSyncService.MAX_MILESTONES_HARD, runs[0].Items__r.size(), 'Cut to the Mule maximum of 200');
        }
    }

    @IsTest
    static void shouldStartEventRun_WhenProjectIsRenamed() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            Test.startTest();
            project.Name = 'EPS Renamed Project';
            update project;
            Test.stopTest();

            Assert.areEqual(1, eventRunCount(), 'A renamed project resyncs its revenue milestones');
        }
    }

    @IsTest
    static void shouldQueueJob_WhenUserEmployeeIdChanges() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        User target = EmburseProjectSyncTestDataFactory.runner();

        Test.startTest();
        target.EE_ID__c = '9' + String.valueOf(Math.abs(Crypto.getRandomInteger())).left(7);
        update target;
        Assert.areEqual(1, Limits.getQueueableJobs(), 'A changed Paylocity id queues the job');
        Test.stopTest();
    }

    @IsTest
    static void shouldQueueNoJob_WhenUserOtherFieldChanges() {
        switchEventSync(true);
        EmburseEventSyncService.resetJobGuard();
        User target = EmburseProjectSyncTestDataFactory.runner();

        Test.startTest();
        target.Title = 'Changed title';
        update target;
        Assert.areEqual(0, Limits.getQueueableJobs(), 'Other user fields are not watched');
        Test.stopTest();
    }
}
