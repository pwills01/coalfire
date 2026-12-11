/**
 * Tests of EmburseProjectSyncPurgeBatch (CRTN-265/246): retention of clean runs and of runs that need attention, active
 * runs are never deleted, items go with their run, bulk delete of 251 runs, and a user who cannot delete.
 *
 * Test.setCreatedDate counts against the DML limit, so the retention test uses a handful of runs and the bulk test calls
 * execute() directly with 251 runs. The batch deletes in user mode: the tests run as the user that
 * EmburseProjectSyncTestDataFactory.grantRunnerAccess gave delete access (System.runAs).
 */
@IsTest
private with sharing class EmburseProjectSyncPurgeBatchTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.createUsers();
    }

    private static Emburse_Project_Sync_Run__c givenRun(String status, Integer ageInDays) {
        Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun(status, 'SCHEDULED', 'ALL', false);
        Test.setCreatedDate(run.Id, System.now().addDays(-ageInDays));
        return run;
    }

    private static Set<Id> remainingRunIds() {
        return new Map<Id, Emburse_Project_Sync_Run__c>([SELECT Id FROM Emburse_Project_Sync_Run__c]).keySet();
    }

    @IsTest
    static void shouldDeleteOnlyRunsPastTheirRetention_WhenBatchRuns() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c oldClean = givenRun('COMPLETED', 100);
            Emburse_Project_Sync_Run__c recentClean = givenRun('COMPLETED', 10);
            Emburse_Project_Sync_Run__c oldAttention = givenRun('FAILED', 100);
            Emburse_Project_Sync_Run__c veryOldAttention = givenRun('FAILED', 400);
            Emburse_Project_Sync_Run__c oldActive = givenRun('RUNNING', 400);

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                Database.executeBatch(new EmburseProjectSyncPurgeBatch(90), 200);
                Test.stopTest();
            }

            Set<Id> remaining = remainingRunIds();
            Assert.isFalse(remaining.contains(oldClean.Id), 'A clean run older than 90 days is deleted');
            Assert.isTrue(remaining.contains(recentClean.Id), 'A recent clean run is kept');
            Assert.isTrue(remaining.contains(oldAttention.Id), 'A run that needs attention is kept four times as long');
            Assert.isFalse(remaining.contains(veryOldAttention.Id), 'It goes after 360 days');
            Assert.isTrue(remaining.contains(oldActive.Id), 'A run that is still active is never deleted');
        }
    }

    @IsTest
    static void shouldUseDefaultRetention_WhenNoValueIsGiven() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c oldClean = givenRun('COMPLETED', EmburseProjectSyncPurgeBatch.DEFAULT_RETENTION_DAYS + 5);
            Emburse_Project_Sync_Run__c recentClean = givenRun('COMPLETED', EmburseProjectSyncPurgeBatch.DEFAULT_RETENTION_DAYS - 5);

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                Database.executeBatch(new EmburseProjectSyncPurgeBatch(0), 200);
                Test.stopTest();
            }

            Set<Id> remaining = remainingRunIds();
            Assert.isFalse(remaining.contains(oldClean.Id), 'Past the default retention');
            Assert.isTrue(remaining.contains(recentClean.Id), 'Within the default retention');
        }
    }

    @IsTest
    static void shouldDeleteItemsWithTheirRun_WhenRunIsPurged() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            Emburse_Project_Sync_Run__c oldClean = givenRun('COMPLETED', 100);
            EmburseProjectSyncTestDataFactory.insertItem(oldClean.Id, milestones[0], 'SENT', null, true);
            EmburseProjectSyncTestDataFactory.insertItem(oldClean.Id, milestones[1], 'SENT', null, true);

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                Database.executeBatch(new EmburseProjectSyncPurgeBatch(), 200);
                Test.stopTest();
            }

            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c], 'Items are children of the run (master-detail)');
            Assert.areEqual(2, [SELECT COUNT() FROM pse__Milestone__c], 'The milestones and their sync fields are untouched');
        }
    }

    @IsTest
    static void shouldCountDeletedRuns_WhenOneChunkOf251IsExecuted() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<Emburse_Project_Sync_Run__c> runs = new List<Emburse_Project_Sync_Run__c>();
            for (Integer i = 0; i < 251; i++) {
                runs.add(EmburseProjectSyncTestDataFactory.buildRun('COMPLETED', 'SCHEDULED', 'ALL', false));
            }
            insert runs;
            EmburseProjectSyncPurgeBatch batch = new EmburseProjectSyncPurgeBatch();

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                batch.execute(null, runs);
                Test.stopTest();
            }

            Assert.areEqual(251, batch.deletedCount, 'Every run is counted');
            Assert.areEqual(0, batch.failedCount, 'No failures');
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Project_Sync_Run__c], 'All runs are gone');
        }
    }

    @IsTest
    static void shouldKeepRuns_WhenUserCannotDelete() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('COMPLETED', 'SCHEDULED', 'ALL', false);
            EmburseProjectSyncPurgeBatch batch = new EmburseProjectSyncPurgeBatch();

            System.runAs(EmburseProjectSyncTestDataFactory.getUser(EmburseProjectSyncTestDataFactory.OPERATOR_ALIAS)) {
                try {
                    batch.execute(null, new List<Emburse_Project_Sync_Run__c>{ run });
                } catch (System.NoAccessException e) {
                    Assert.isNotNull(e.getMessage(), 'User mode refuses the delete');
                }
            }

            Assert.areEqual(0, batch.deletedCount, 'Nothing deleted without the permission');
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Project_Sync_Run__c], 'The run is kept');
        }
    }

    @IsTest
    static void shouldIgnoreEmptyChunk_WhenScopeIsEmpty() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncPurgeBatch batch = new EmburseProjectSyncPurgeBatch();

            batch.execute(null, new List<Emburse_Project_Sync_Run__c>());
            batch.finish(null);

            Assert.areEqual(0, batch.deletedCount, 'Nothing to count');
        }
    }
}
