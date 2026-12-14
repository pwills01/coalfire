/**
 * Tests of EmburseEventSyncQueueable (CRTN-265/246): the run it starts (trigger EVENT, mode BY_ID), the revenue filter,
 * the maximum, the kill switch and the quiet end while a run is active.
 */
@IsTest
private with sharing class EmburseEventSyncQueueableTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.createUsers();
    }

    private static EmburseProjectSyncService.Settings switchedOn() {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
        settings.eventSyncEnabled = true;
        EmburseProjectSyncService.settingsOverride = settings;
        return settings;
    }

    private static EmburseEventSyncService.EventSet projectEvent(pse__Proj__c project) {
        EmburseEventSyncService.EventSet events = new EmburseEventSyncService.EventSet();
        events.projectIds.add(project.Id);
        return events;
    }

    private static List<Emburse_Project_Sync_Run__c> eventRuns() {
        return [
            SELECT Id, Mode__c, Dry_Run__c, Trigger__c, (SELECT Id, Milestone__c FROM Items__r)
            FROM Emburse_Project_Sync_Run__c
            WHERE Trigger__c = 'EVENT'
        ];
    }

    @IsTest
    static void shouldStartEventRun_WhenMilestonesChanged() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            switchedOn();
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-event-1"}'));
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(project, 2);

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project)).execute(null); // direct call: a queueable cannot chain the run job in a test
            Test.stopTest();

            List<Emburse_Project_Sync_Run__c> runs = eventRuns();
            Assert.areEqual(1, runs.size(), 'One EVENT run');
            Assert.areEqual('BY_ID', runs[0].Mode__c, 'The run names its milestones');
            Assert.areEqual(true, runs[0].Dry_Run__c, 'The dry run flag follows the setting (the test setting is a check only)');
            Assert.areEqual(milestones.size(), runs[0].Items__r.size(), 'One item per milestone');
        }
    }

    @IsTest
    static void shouldSendOnlyRevenueMilestones_WhenProjectHasOtherMilestones() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            switchedOn();
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-event-2"}'));
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            List<pse__Milestone__c> revenue = EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseProjectSyncTestDataFactory.insertMilestonesNamed(project, 2, ' Other Milestone');

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project)).execute(null); // direct call: a queueable cannot chain the run job in a test
            Test.stopTest();

            List<Emburse_Project_Sync_Run__c> runs = eventRuns();
            Assert.areEqual(1, runs.size(), 'One EVENT run');
            Assert.areEqual(1, runs[0].Items__r.size(), 'Only the revenue milestone');
            Assert.areEqual(revenue[0].Id, runs[0].Items__r[0].Milestone__c, 'It is the revenue milestone');
        }
    }

    @IsTest
    static void shouldCutToMaximum_WhenMoreMilestonesThanTheRunTakes() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.Settings settings = switchedOn();
            settings.maxMilestonesPerRun = 2;
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-event-3"}'));
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 3);

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project)).execute(null); // direct call: a queueable cannot chain the run job in a test
            Test.stopTest();

            List<Emburse_Project_Sync_Run__c> runs = eventRuns();
            Assert.areEqual(1, runs.size(), 'One EVENT run');
            Assert.areEqual(2, runs[0].Items__r.size(), 'Cut to the maximum; the daily run covers the rest');
        }
    }

    @IsTest
    static void shouldStartNoRun_WhenSwitchWasTurnedOffBeforeExecution() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.Settings settings = switchedOn();
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            settings.eventSyncEnabled = false;

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project)).execute(null); // direct call: a queueable cannot chain the run job in a test
            Test.stopTest();

            Assert.areEqual(0, eventRuns().size(), 'The switch is read again when the job runs');
        }
    }

    private static Integer queuedEventJobs() {
        return [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'EmburseEventSyncQueueable'];
    }

    @IsTest
    static void shouldQueueItselfAgain_WhenARunIsActive() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            switchedOn();
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseProjectSyncTestDataFactory.insertRun(EmburseProjectSyncService.STATUS_RUNNING, 'MANUAL', 'ALL', true);

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project)).execute(null); // direct call: a queueable cannot chain the run job in a test
            Test.stopTest();

            Assert.areEqual(0, eventRuns().size(), 'No second run while one is active');
            Assert.areEqual(1, queuedEventJobs(), 'The change is not lost: the job waits and tries again');
        }
    }

    @IsTest
    static void shouldGiveUpToTheDailyRun_WhenTheLastTryFindsARunActive() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            switchedOn();
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            EmburseProjectSyncTestDataFactory.insertRun(EmburseProjectSyncService.STATUS_RUNNING, 'MANUAL', 'ALL', true);

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project), EmburseEventSyncQueueable.MAX_ATTEMPTS).execute(null);
            Test.stopTest();

            Assert.areEqual(0, eventRuns().size(), 'No second run while one is active');
            Assert.areEqual(0, queuedEventJobs(), 'After the last try the daily run covers the change');
        }
    }

    @IsTest
    static void shouldStartNoRun_WhenNothingResolves() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            switchedOn();
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestonesNamed(project, 1, ' Other Milestone');

            Test.startTest();
            new EmburseEventSyncQueueable(projectEvent(project)).execute(null); // direct call: a queueable cannot chain the run job in a test
            Test.stopTest();

            Assert.areEqual(0, eventRuns().size(), 'No revenue milestone, no run');
        }
    }

    @IsTest
    static void shouldMapEventTriggerToMuleEvent_WhenBuildingRequest() {
        Assert.areEqual('EVENT', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_EVENT), 'EVENT is sent as EVENT');
        Assert.areEqual('SCHEDULED', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_SCHEDULED), 'The daily job is unchanged');
        Assert.areEqual('MANUAL', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_MANUAL), 'A manual sync is unchanged');
    }
}
