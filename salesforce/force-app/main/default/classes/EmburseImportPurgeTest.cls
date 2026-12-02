/**
 * Tests of EmburseImportPurgeBatch and EmburseImportPurgeScheduler (CRTN-234/245, 2026-11-30).
 * The tests run as the deploying user (a System Administrator can delete runs). Dates are set with Test.setCreatedDate.
 */
@IsTest
private class EmburseImportPurgeTest {

    private static Emburse_Import_Run__c insertRun(String status, Integer ageInDays, Decimal rejected) {
        Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun(status, EmburseImportService.TRIGGER_SCHEDULED);
        run.Rejected__c = rejected;
        insert run;
        Test.setCreatedDate(run.Id, System.now().addDays(-ageInDays));
        return run;
    }

    private static Set<Id> remainingIds() {
        return new Map<Id, Emburse_Import_Run__c>([SELECT Id FROM Emburse_Import_Run__c]).keySet();
    }

    @IsTest
    static void shouldDeleteOnlyRunsPastTheirRetention_WhenPurgeRuns() {
        // Given
        Emburse_Import_Run__c cleanOld = insertRun('COMPLETED', 100, 0);
        Emburse_Import_Run__c cleanRecent = insertRun('COMPLETED', 10, 0);
        Emburse_Import_Run__c failedMid = insertRun('FAILED', 100, 0);
        Emburse_Import_Run__c failedOld = insertRun('FAILED', 400, 0);
        Emburse_Import_Run__c rejectedMid = insertRun('COMPLETED', 100, 2);
        Emburse_Import_Run__c activeOld = insertRun('RUNNING', 200, 0);
        EmburseImportPurgeBatch purge = new EmburseImportPurgeBatch();

        // When
        Test.startTest();
        Database.executeBatch(purge, 200);
        Test.stopTest();

        // Then
        Set<Id> remaining = remainingIds();
        Assert.isFalse(remaining.contains(cleanOld.Id), 'A clean run older than 90 days is deleted');
        Assert.isFalse(remaining.contains(failedOld.Id), 'A failed run older than 365 days is deleted');
        Assert.isTrue(remaining.contains(cleanRecent.Id), 'A recent clean run is kept');
        Assert.isTrue(remaining.contains(failedMid.Id), 'A failed run of 100 days is kept (365 days)');
        Assert.isTrue(remaining.contains(rejectedMid.Id), 'A run with rejected lines needs attention and is kept for 365 days');
        Assert.isTrue(remaining.contains(activeOld.Id), 'A run that is still active is never deleted');
        Assert.areEqual(4, remaining.size(), 'Exactly the four kept runs remain');
    }

    @IsTest
    static void shouldDeleteEveryEligibleRun_WhenMoreThanOneChunkWorthExists() {
        // Given: 251 clean runs and one active run; a retention of -1 day makes every clean run eligible
        EmburseImportTestDataFactory.insertRuns(251, 'COMPLETED');
        Emburse_Import_Run__c active = EmburseImportTestDataFactory.buildRun('QUEUED', EmburseImportService.TRIGGER_SCHEDULED);
        insert active;
        EmburseImportPurgeBatch purge = new EmburseImportPurgeBatch(-1, 365);

        // When (the batch size covers all records because a test runs one chunk only)
        Test.startTest();
        Database.executeBatch(purge, 300);
        Test.stopTest();

        // Then
        Set<Id> remaining = remainingIds();
        Assert.areEqual(1, remaining.size(), 'Only the active run remains');
        Assert.isTrue(remaining.contains(active.Id), 'The active run is kept');
    }

    @IsTest
    static void shouldCountDeletedRuns_WhenExecuteIsCalledDirectly() {
        // Given
        List<Emburse_Import_Run__c> runs = EmburseImportTestDataFactory.insertRuns(3, 'COMPLETED');
        EmburseImportPurgeBatch purge = new EmburseImportPurgeBatch();

        // When
        Test.startTest();
        purge.execute(null, runs);
        purge.execute(null, new List<Emburse_Import_Run__c>());
        purge.finish(null);
        Test.stopTest();

        // Then
        Assert.areEqual(3, purge.deletedCount, 'Three runs deleted');
        Assert.areEqual(0, purge.failedCount, 'None failed');
        Assert.areEqual(0, remainingIds().size(), 'The runs are gone');
    }

    @IsTest
    static void shouldScheduleReplaceAndUnscheduleTheJob() {
        // Given / When
        Test.startTest();
        Id first = EmburseImportPurgeScheduler.schedule(3, 0);
        Id second = EmburseImportPurgeScheduler.schedule(4, 30);
        List<CronTrigger> afterSchedule = EmburseImportPurgeScheduler.findJobs();
        Integer aborted = EmburseImportPurgeScheduler.unschedule();
        Test.stopTest();

        // Then
        Assert.areNotEqual(first, second, 'Scheduling again creates a new job');
        Assert.areEqual(1, afterSchedule.size(), 'Only one job exists under the fixed name');
        Assert.areEqual('0 30 4 * * ?', afterSchedule[0].CronExpression, 'The second time replaced the first');
        Assert.areEqual(1, aborted, 'One job aborted');
        Assert.areEqual(0, EmburseImportPurgeScheduler.findJobs().size(), 'No job left');
    }

    @IsTest
    static void shouldRefuseInvalidTimes_WhenScheduling() {
        for (List<Integer> hourAndMinute : new List<List<Integer>>{ new List<Integer>{ 24, 0 }, new List<Integer>{ -1, 0 }, new List<Integer>{ 3, 60 }, new List<Integer>{ null, 0 } }) {
            try {
                EmburseImportPurgeScheduler.schedule(hourAndMinute[0], hourAndMinute[1]);
                Assert.fail('Expected EmburseImportException for ' + hourAndMinute);
            } catch (EmburseImportException e) {
                Assert.isTrue(e.getMessage().contains('must be between'), 'The message explains the range');
            }
        }
    }

    @IsTest
    static void shouldStartThePurgeBatch_WhenTheScheduledJobFires() {
        // Given
        Emburse_Import_Run__c cleanOld = insertRun('COMPLETED', 100, 0);

        // When
        Test.startTest();
        new EmburseImportPurgeScheduler().execute(null);
        Test.stopTest();

        // Then
        Assert.isFalse(remainingIds().contains(cleanOld.Id), 'The job started the purge, which deleted the old clean run');
    }
}
