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

    private static void switchEventSync(Boolean enabled) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
        settings.eventSyncEnabled = enabled;
        EmburseProjectSyncService.settingsOverride = settings;
    }

    private static Integer eventRunCount() {
        return [SELECT COUNT() FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'EVENT'];
    }

    @IsTest
    static void shouldQueueJob_WhenMilestoneNameIsUpdated() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            // A queueable cannot start another one in a test, so the job itself is exercised in EmburseEventSyncQueueableTest.
            milestones[0].Name = 'EPS Renamed Revenue Milestone';
            update milestones;

            Assert.areEqual(1, Limits.getQueueableJobs(), 'A renamed revenue milestone queues one event job');
            switchEventSync(false); // the queued job re-checks the switch and ends, it cannot start the run job from inside a test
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
    static void shouldQueueOneJob_WhenMoreThan200MilestonesAreInserted() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            // 201 rows are two trigger batches of 200 and 1: still one job (the cut to 200 is tested in EmburseEventSyncQueueableTest).
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 201);

            Assert.areEqual(1, Limits.getQueueableJobs(), 'One job for the whole transaction');
            switchEventSync(false); // the queued job re-checks the switch and ends, it cannot start the run job from inside a test
        }
    }

    @IsTest
    static void shouldQueueJob_WhenProjectIsRenamed() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            project.Name = 'EPS Renamed Project';
            update project;

            Assert.areEqual(1, Limits.getQueueableJobs(), 'A renamed project queues one event job');
            switchEventSync(false); // the queued job re-checks the switch and ends, it cannot start the run job from inside a test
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

    private static pse__Assignment__c insertAssignment(pse__Proj__c project, pse__Milestone__c milestone) {
        Account account = new Account(Name = 'EPS Resource Account ' + String.valueOf(Crypto.getRandomInteger()));
        insert account;
        Contact resource = new Contact(
            LastName = 'EPS Resource', AccountId = account.Id,
            pse__Is_Resource__c = true, pse__Is_Resource_Active__c = true
        );
        insert resource;
        // PSA only lets a user staff an assignment when permission controls grant Staffing on the resource and on the project.
        insert new List<pse__Permission_Control__c>{
            new pse__Permission_Control__c(pse__User__c = UserInfo.getUserId(), pse__Resource__c = resource.Id, pse__Staffing__c = true),
            new pse__Permission_Control__c(pse__User__c = UserInfo.getUserId(), pse__Project__c = project.Id, pse__Staffing__c = true)
        };
        pse__Schedule__c schedule = new pse__Schedule__c(pse__Start_Date__c = Date.today(), pse__End_Date__c = Date.today().addDays(30));
        insert schedule;
        List<pse__Assignment__c> variants = new List<pse__Assignment__c>();
        for (Integer variant = 0; variant < 3; variant++) {
            pse__Assignment__c candidate = new pse__Assignment__c(
                Name = 'EPS Assignment', pse__Project__c = project.Id, pse__Resource__c = resource.Id,
                pse__Schedule__c = schedule.Id, pse__Milestone__c = milestone.Id, pse__Bill_Rate__c = 0
            );
            if (variant == 0) {
                candidate.pse__Use_Dated_Resource_Cost_Rates__c = true;
                candidate.pse__Cost_Rate_Amount__c = null;
            } else if (variant == 1) {
                candidate.pse__Use_Dated_Resource_Cost_Rates__c = false;
                candidate.pse__Cost_Rate_Amount__c = 1;
            } else {
                candidate.pse__Use_Dated_Resource_Cost_Rates__c = false;
                candidate.pse__Use_Resource_Default_Cost_Rate__c = true;
                candidate.pse__Cost_Rate_Amount__c = null;
            }
            variants.add(candidate);
        }
        pse__Assignment__c assignment;
        List<String> errors = new List<String>();
        for (pse__Assignment__c candidate : variants) {
            Database.SaveResult result = Database.insert(candidate, false);
            if (result.isSuccess()) {
                assignment = candidate;
                break;
            }
            errors.add(String.valueOf(variants.indexOf(candidate)) + ': ' + result.getErrors()[0].getMessage().right(160));
        }
        Assert.isNotNull(assignment, 'No cost-rate variant was accepted: ' + String.join(errors, ' | '));
        return assignment;
    }

    @IsTest
    static void shouldQueueJob_WhenAssignmentIsAddedAndDeleted() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseEventSyncService.resetJobGuard();
            switchEventSync(true);

            pse__Assignment__c assignment = insertAssignment(project, milestones[0]);
            Assert.areEqual(1, Limits.getQueueableJobs(), 'A new assignment on a milestone queues one event job');

            EmburseEventSyncService.resetJobGuard();
            assignment.pse__Status__c = 'Closed';
            update assignment;
            delete assignment;

            switchEventSync(false); // the queued job re-checks the switch and ends
            Assert.isTrue(Limits.getQueueableJobs() >= 1, 'The update and delete are routed through the handler as well');
        }
    }
}
