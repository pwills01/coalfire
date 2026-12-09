/**
 * Tests of EmburseProjectSyncPoller (CRTN-265/246).
 *
 * The poller is run directly (execute(null)) inside Test.startTest(). Test.stopTest() is the last statement of each test,
 * after the assertions, inside System.runAs: it runs the job the poller enqueued as the test user (a job left to run at
 * the end of the test would run as the deploying user, who has no access to the new fields). The number of enqueued jobs
 * is read with Limits.getQueueableJobs() before that.
 */
@IsTest
private with sharing class EmburseProjectSyncPollerTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.grantRunnerAccess();
    }

    private static final String MULE_RUN_ID = 'mule-1';

    private class Fixture {
        List<pse__Milestone__c> milestones;
        Emburse_Project_Sync_Run__c run;
    }

    private static Fixture givenRunningRun(Integer count, Boolean dryRun) {
        EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
        EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, null, null);
        Fixture fixture = new Fixture();
        fixture.milestones = EmburseProjectSyncTestDataFactory.insertMilestones(count);
        fixture.run = EmburseProjectSyncTestDataFactory.insertRunWithPendingItems(
            fixture.milestones, EmburseProjectSyncService.STATUS_RUNNING, EmburseProjectSyncService.TRIGGER_MANUAL, dryRun
        );
        fixture.run.Run_Id__c = MULE_RUN_ID;
        update fixture.run;
        return fixture;
    }

    /** @return number of queueable jobs the poller enqueued */
    private static Integer runPoller(Id runId, Integer attempt, HttpCalloutMock mock) {
        Test.setMock(HttpCalloutMock.class, mock);
        Test.startTest();
        new EmburseProjectSyncPoller(runId, attempt).execute(null);
        return Limits.getQueueableJobs();
    }

    private static Emburse_Project_Sync_Run__c reload(Id runId) {
        return EmburseProjectSyncService.getRunForJob(runId);
    }

    private static HttpCalloutMock report(String status, List<Map<String, Object>> entries, Boolean includeOutcomes) {
        return new EmburseProjectSyncTestDataFactory.MockResponse(
            200, EmburseProjectSyncTestDataFactory.reportJson(status, entries, includeOutcomes)
        );
    }

    @IsTest
    static void shouldApplyOutcomes_WhenReportIsFinal() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(3, false);
            List<Map<String, Object>> entries = new List<Map<String, Object>>{
                EmburseProjectSyncTestDataFactory.outcomeEntry(fixture.milestones[0].Id, 'SENT', null),
                EmburseProjectSyncTestDataFactory.outcomeEntry(fixture.milestones[1].Id, 'CLOSED', null),
                EmburseProjectSyncTestDataFactory.outcomeEntry(fixture.milestones[2].Id, 'FAILED', 'HTTP_500')
            };

            Integer jobs = runPoller(fixture.run.Id, 1, report('COMPLETED_WITH_ERRORS', entries, true));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Id runId = fixture.run.Id;
            Assert.areEqual('COMPLETED_WITH_ERRORS', saved.Status__c, 'Final status from Mule');
            Assert.areEqual(1, saved.Poll_Attempts__c, 'Poll attempt recorded');
            Assert.areEqual(1, saved.Sent_Count__c, 'Counts copied');
            Assert.areEqual(0, jobs, 'No further poll after a final report');
            Assert.areEqual(1, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Synced'], 'Sent milestone');
            Assert.areEqual(1, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Closed in Emburse'], 'Closed milestone');
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Outcome__c = 'FAILED' AND Retry_Class__c = 'RETRYABLE'], 'Failed item can be retried');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldRequestRunReportByMuleRunId_WhenPolling() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(1, false);

            runPoller(fixture.run.Id, 1, report('RUNNING', new List<Map<String, Object>>(), true));

            HttpRequest request = EmburseProjectSyncTestDataFactory.capturedRequests[0];
            Assert.areEqual('callout:Mule_Integration_API/prc-project-feed/api/v1/feed-runs/' + MULE_RUN_ID, request.getEndpoint(), 'Endpoint');
            Assert.areEqual('GET', request.getMethod(), 'Method');
            Assert.isNull(request.getHeader('X-APIM-ID'), 'The External Credential adds this header, never the code');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldFallBackToExceptions_WhenOldMuleBuildSendsNoOutcomes() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(3, false);
            List<Map<String, Object>> entries = new List<Map<String, Object>>{
                EmburseProjectSyncTestDataFactory.outcomeEntry(fixture.milestones[0].Id, 'HELD', 'CLIENT_MISSING')
            };

            runPoller(fixture.run.Id, 1, report('COMPLETED_WITH_ERRORS', entries, false));

            Id runId = fixture.run.Id;
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Outcome__c = 'HELD' AND Retry_Class__c = 'DATA_FIX'], 'Held item');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Outcome__c = 'SENT' AND Reason__c = 'INFERRED_FROM_COUNTS'], 'Others are inferred as sent');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldKeepPollingAndLeaveItemsPending_WhenRunIsStillRunning() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(2, false);

            Integer jobs = runPoller(fixture.run.Id, 1, report('RUNNING', new List<Map<String, Object>>(), true));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Id runId = fixture.run.Id;
            Assert.areEqual('RUNNING', saved.Status__c, 'Not final');
            Assert.areEqual(1, jobs, 'The next poll is queued');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Outcome__c = null], 'Items stay pending');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldSetUnknownAndFailPendingItems_WhenPollLimitIsReached() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(2, false);
            for (pse__Milestone__c milestone : fixture.milestones) {
                milestone.Emburse_Allocation_Sync_Status__c = 'Queued';
            }
            update fixture.milestones;

            Integer jobs = runPoller(fixture.run.Id, 3, report('RUNNING', new List<Map<String, Object>>(), true));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Id runId = fixture.run.Id;
            Assert.areEqual('UNKNOWN', saved.Status__c, 'Give up after Max_Poll_Attempts__c (3)');
            Assert.isTrue(saved.Error_Text__c.contains('after 3 polls'), 'Error text');
            Assert.areEqual(0, jobs, 'No further poll');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Reason__c = 'RUN_UNKNOWN' AND Retry_Class__c = 'RETRYABLE'], 'Items can be retried');
            Assert.areEqual(2, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Failed'], 'Milestones leave Queued');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldSetUnknownAtOnce_WhenMuleDoesNotKnowTheRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(1, false);

            Integer jobs = runPoller(fixture.run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(404, '{"error":"unknown run"}'));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Assert.areEqual('UNKNOWN', saved.Status__c, 'A 404 will not fix itself');
            Assert.isTrue(saved.Error_Text__c.contains('HTTP 404'), 'Status code recorded');
            Assert.areEqual(0, jobs, 'No further poll');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldKeepPolling_WhenMuleAnswers5xxOr429() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(1, false);

            Integer jobs = runPoller(fixture.run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(503, 'unavailable'));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Assert.areEqual('RUNNING', saved.Status__c, 'A transient answer does not end the run');
            Assert.isTrue(saved.Error_Text__c.contains('HTTP 503'), 'Status code recorded');
            Assert.isFalse(saved.Error_Text__c.contains('unavailable'), 'The response body is never stored');
            Assert.areEqual(1, jobs, 'The next poll is queued');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldKeepPolling_WhenPollTimesOut() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(1, false);

            Integer jobs = runPoller(fixture.run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(true));

            Assert.areEqual('RUNNING', reload(fixture.run.Id).Status__c, 'A timeout does not end the run');
            Assert.areEqual(1, jobs, 'The next poll is queued');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldKeepPolling_WhenReportBodyIsUnreadable() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(1, false);

            Integer jobs = runPoller(fixture.run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(200, '<html>'));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Assert.areEqual('RUNNING', saved.Status__c, 'Unreadable body is transient');
            Assert.isTrue(saved.Error_Text__c.contains('could not be read'), 'Error text');
            Assert.areEqual(1, jobs, 'The next poll is queued');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldReleaseItems_WhenMuleReportsFailedRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenRunningRun(2, false);
            String body = '{"status":"FAILED","error":{"code":"EMBURSE_AUTH","message":"denied"}}';

            runPoller(fixture.run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(200, body));

            Emburse_Project_Sync_Run__c saved = reload(fixture.run.Id);
            Id runId = fixture.run.Id;
            Assert.areEqual('FAILED', saved.Status__c, 'Mule status');
            Assert.areEqual('EMBURSE_AUTH: denied', saved.Error_Text__c, 'Error code and message');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Reason__c = 'RUN_FAILED'], 'Pending items get a final outcome');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldDoNothing_WhenRunHasNoMuleRunIdOrIsFinal() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
            Emburse_Project_Sync_Run__c withoutId = EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);
            Emburse_Project_Sync_Run__c finalRun = EmburseProjectSyncTestDataFactory.insertRun('COMPLETED', 'MANUAL', 'ALL', false);
            finalRun.Run_Id__c = MULE_RUN_ID;
            update finalRun;

            runPoller(withoutId.Id, 1, report('RUNNING', new List<Map<String, Object>>(), true));
            new EmburseProjectSyncPoller(finalRun.Id, 1).execute(null);

            Assert.areEqual(0, EmburseProjectSyncTestDataFactory.capturedRequests.size(), 'No callout');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }
}
