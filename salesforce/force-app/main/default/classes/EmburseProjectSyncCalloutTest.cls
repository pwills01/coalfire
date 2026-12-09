/**
 * Tests of EmburseProjectSyncCallout (CRTN-265/246).
 *
 * The callout is run directly (execute(null)) inside Test.startTest(). Test.stopTest() is the last statement of each test,
 * after the assertions, inside System.runAs: it runs the job the callout enqueued as the test user (a job left to run at
 * the end of the test would run as the deploying user, who has no access to the new fields). The number of enqueued jobs
 * is read with Limits.getQueueableJobs() before that.
 */
@IsTest
private with sharing class EmburseProjectSyncCalloutTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.grantRunnerAccess();
    }

    private static final String ENDPOINT = 'callout:Mule_Integration_API/prc-project-feed/api/v1/feed-runs';

    private static Emburse_Project_Sync_Run__c givenQueuedRun(Integer milestoneCount) {
        EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
        List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(milestoneCount);
        return EmburseProjectSyncTestDataFactory.insertRunWithPendingItems(
            milestones, EmburseProjectSyncService.STATUS_QUEUED, EmburseProjectSyncService.TRIGGER_MANUAL, false
        );
    }

    /** @return number of queueable jobs the callout enqueued */
    private static Integer runCallout(Id runId, Integer attempt, HttpCalloutMock mock) {
        Test.setMock(HttpCalloutMock.class, mock);
        Test.startTest();
        new EmburseProjectSyncCallout(runId, attempt).execute(null);
        return Limits.getQueueableJobs();
    }

    private static Emburse_Project_Sync_Run__c reload(Id runId) {
        return EmburseProjectSyncService.getRunForJob(runId);
    }

    @IsTest
    static void shouldStoreRunIdAndQueuePoll_WhenMuleAccepts() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(3);

            Integer jobs = runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-77","status":"QUEUED"}'));

            Emburse_Project_Sync_Run__c saved = reload(run.Id);
            Assert.areEqual('mule-77', saved.Run_Id__c, 'Mule run id stored');
            Assert.areEqual('QUEUED', saved.Status__c, 'The poller moves the run on');
            Assert.isNull(saved.Error_Text__c, 'No error');
            Assert.areEqual(1, jobs, 'The poller is queued');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldSendContractRequestWithoutApimHeader_WhenStartingARun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(3);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-1"}'));

            Assert.areEqual(1, EmburseProjectSyncTestDataFactory.capturedRequests.size(), 'One POST');
            HttpRequest request = EmburseProjectSyncTestDataFactory.capturedRequests[0];
            Assert.areEqual(ENDPOINT, request.getEndpoint(), 'Named Credential and path from the setting');
            Assert.areEqual('POST', request.getMethod(), 'Method');
            Assert.isNull(request.getHeader('X-APIM-ID'), 'The External Credential adds this header, never the code');
            Assert.areEqual(String.valueOf(run.Id), request.getHeader('x-correlation-id'), 'Correlation id is the run record id');
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(request.getBody());
            Assert.areEqual('BY_ID', body.get('mode'), 'Mode');
            Assert.areEqual('MANUAL', body.get('trigger'), 'Trigger');
            Assert.areEqual(false, body.get('dryRun'), 'Dry run flag');
            Assert.areEqual(3, ((List<Object>) body.get('milestoneIds')).size(), 'All pending milestones are sent');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldSendNoMilestoneIds_WhenRunModeIsAll() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('QUEUED', 'SCHEDULED', 'ALL', false);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-2"}'));

            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(EmburseProjectSyncTestDataFactory.capturedRequests[0].getBody());
            Assert.areEqual('ALL', body.get('mode'), 'Mode');
            Assert.areEqual('SCHEDULED', body.get('trigger'), 'Trigger');
            Assert.isFalse(body.containsKey('milestoneIds'), 'ALL sends no ids');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldSendAtMostTwoHundredIds_WhenMoreThanTwoHundredAreLinked() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(251);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-3"}'));

            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(EmburseProjectSyncTestDataFactory.capturedRequests[0].getBody());
            Assert.areEqual(200, ((List<Object>) body.get('milestoneIds')).size(), 'The Mule limit of 200 ids is respected');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldSetConflictAndReleaseMilestones_WhenMuleAnswers409() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(2);
            List<pse__Milestone__c> milestones = [SELECT Id FROM pse__Milestone__c];
            for (pse__Milestone__c milestone : milestones) {
                milestone.Emburse_Allocation_Sync_Status__c = 'Queued';
            }
            update milestones;

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(409, '{"error":{"code":"RUN_ACTIVE"}}'));

            Emburse_Project_Sync_Run__c saved = reload(run.Id);
            Id runId = run.Id;
            Assert.areEqual('CONFLICT', saved.Status__c, 'Conflict status');
            Assert.isNotNull(saved.Finished_At__c, 'Finish time set');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Reason__c = 'RUN_CONFLICT' AND Retry_Class__c = 'RETRYABLE'], 'Items become retryable');
            Assert.areEqual(2, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Not Synced'], 'Milestones leave Queued without a failure');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldKeepRunQueuedAndQueueRetry_WhenFirstAttemptGets5xx() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(1);

            Integer jobs = runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(503, 'unavailable'));

            Emburse_Project_Sync_Run__c saved = reload(run.Id);
            Assert.areEqual('QUEUED', saved.Status__c, 'Not final yet');
            Assert.isTrue(saved.Error_Text__c.contains('HTTP 503'), 'Status code recorded');
            Assert.isFalse(saved.Error_Text__c.contains('unavailable'), 'The response body is never stored');
            Assert.areEqual(1, jobs, 'One retry callout is queued');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldFail_WhenSecondAttemptGets5xx() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(1);

            Integer jobs = runCallout(run.Id, 2, new EmburseProjectSyncTestDataFactory.MockResponse(500, 'boom'));

            Emburse_Project_Sync_Run__c saved = reload(run.Id);
            Assert.areEqual('FAILED', saved.Status__c, 'Only one retry');
            Assert.isTrue(saved.Error_Text__c.contains('after the retry'), 'Error says the retry was used');
            Assert.areEqual(0, jobs, 'No third attempt');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldFailAndMakeItemsRetryable_WhenMuleAnswers400() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(2);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(400, '{"error":"bad"}'));

            Id runId = run.Id;
            Assert.areEqual('FAILED', reload(run.Id).Status__c, 'Client error is final');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Outcome__c = 'FAILED' AND Reason__c = 'RUN_FAILED' AND Retry_Class__c = 'RETRYABLE'], 'Items can be retried');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldFailWithoutRetry_WhenCalloutTimesOut() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(1);

            Integer jobs = runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(true));

            Emburse_Project_Sync_Run__c saved = reload(run.Id);
            Assert.areEqual('FAILED', saved.Status__c, 'Timeout is final');
            Assert.isTrue(saved.Error_Text__c.contains('could not be reached'), 'Error text');
            Assert.areEqual(0, jobs, 'A timeout is not retried: Mule may have accepted the run');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldFail_WhenAcceptedAnswerHasNoRunId() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenQueuedRun(1);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, ''));

            Emburse_Project_Sync_Run__c saved = reload(run.Id);
            Assert.areEqual('FAILED', saved.Status__c, 'Without a run id nothing can be polled');
            Assert.isTrue(saved.Error_Text__c.contains('no run id'), 'Error text');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldFail_WhenByIdRunHasNoMilestones() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('QUEUED', 'MANUAL', 'BY_ID', false);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"x"}'));

            Assert.areEqual('FAILED', reload(run.Id).Status__c, 'An empty request is not sent');
            Assert.areEqual(0, EmburseProjectSyncTestDataFactory.capturedRequests.size(), 'No callout');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }

    @IsTest
    static void shouldDoNothing_WhenRunIsNoLongerQueued() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);

            runCallout(run.Id, 1, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"x"}'));

            Assert.areEqual(0, EmburseProjectSyncTestDataFactory.capturedRequests.size(), 'A run that already started is not started twice');
            Assert.areEqual('RUNNING', reload(run.Id).Status__c, 'Status unchanged');
            Test.stopTest(); // runs the queued job as the test user, after the assertions
        }
    }
}
