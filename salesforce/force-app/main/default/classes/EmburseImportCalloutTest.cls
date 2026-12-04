/**
 * Tests of EmburseImportCallout (CRTN-234/245) with HttpCalloutMock. Written locally; NOT executed (no org call was made).
 * The job is run directly with execute(null) inside Test.startTest(); Limits.getQueueableJobs() is read before
 * Test.stopTest() because stopTest restores the limits.
 */
@IsTest
private class EmburseImportCalloutTest {

    @TestSetup
    static void grantAccess() {
        EmburseImportTestDataFactory.grantRunnerAccess();
    }

    private static Emburse_Import_Run__c insertQueuedRun() {
        Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('QUEUED', 'MANUAL_BY_REPORT');
        run.Report_Ids__c = 'PR0053897312,AB12';
        run.Requested_By__c = UserInfo.getUserId();
        insert run;
        EmburseImportTestDataFactory.capturedRequests = new List<HttpRequest>();
        return run;
    }

    private static Emburse_Import_Run__c reload(Id runId) {
        return EmburseImportService.getRunForJob(runId);
    }

    @IsTest
    static void shouldStoreRunIdAndEnqueuePoller_WhenMuleAnswers202() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(202, '{"runId":"mule-run-1","status":"QUEUED","dryRun":true}'));

            // When
            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            // Then
            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('mule-run-1', result.Run_Id__c, 'Mule run id stored');
            Assert.areEqual('QUEUED', result.Status__c, 'Status stays QUEUED until the poller reports');
            Assert.areEqual(1, queued, 'The poller is enqueued');
    
        }
    }

    @IsTest
    static void shouldPostJsonToNamedCredentialWithoutApimHeader_WhenStartingRun() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(202, '{"runId":"mule-run-1"}'));

            // When
            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Test.stopTest();

            // Then
            // stopTest also runs the queued first poll, so the POST is followed by one GET.
            Assert.areEqual(2, EmburseImportTestDataFactory.capturedRequests.size(), 'The POST, then the first poll');
            HttpRequest request = EmburseImportTestDataFactory.capturedRequests[0];
            Assert.areEqual('POST', request.getMethod(), 'POST');
            Assert.areEqual('callout:Mule_Integration_API/prc-expense-import/api/v1/expense-imports', request.getEndpoint(), 'Named Credential plus the configured path');
            Assert.isNull(request.getHeader('X-APIM-ID'), 'The secret header comes from the External Credential, never from code');
            Assert.areEqual('application/json', request.getHeader('Content-Type'), 'JSON body');
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(request.getBody());
            Assert.areEqual('MANUAL_BY_REPORT', body.get('trigger'), 'trigger in body');
            Assert.areEqual(2, ((List<Object>) body.get('reportIds')).size(), 'reportIds in body');
            Assert.areEqual((String) UserInfo.getUserId(), body.get('requestedBy'), 'requestedBy is the user id only');
    
        }
    }

    @IsTest
    static void shouldFail_WhenMuleAccepts202WithoutRunId() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(202, '{"status":"QUEUED"}'));

            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('FAILED', result.Status__c, 'No run id means FAILED');
            Assert.isTrue(result.Error_Text__c.contains('no run id'), 'Reason recorded');
            Assert.areEqual(0, queued, 'No poller without a run id');
    
        }
    }

    @IsTest
    static void shouldSetConflictAndNotify_WhenMuleAnswers409() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = insertQueuedRun();
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, null, 'ops@example.com');
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(409, '{"code":"APP:CONFLICT","message":"A run is active"}'));

            // When
            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Integer mails = Limits.getEmailInvocations();
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            // Then
            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('CONFLICT', result.Status__c, '409 gives CONFLICT');
            Assert.isNotNull(result.Finished_At__c, 'Final status has a finish time');
            Assert.isFalse(result.Error_Text__c.contains('A run is active'), 'The response body is not copied');
            Assert.areEqual(1, mails, 'Failure notification sent');
            Assert.areEqual(0, queued, 'No poller after a conflict');
    
        }
    }

    @IsTest
    static void shouldScheduleOneRetry_WhenFirstAttemptGets5xx() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(503, 'unavailable'));

            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            // stopTest runs the delayed retry, which gets the same 503 and ends the run.
            Assert.areEqual('FAILED', result.Status__c, 'The retry also got 503, so the run is FAILED');
            Assert.isTrue(result.Error_Text__c.contains('HTTP 503'), 'Status code recorded');
            Assert.areEqual(1, queued, 'The retry job is enqueued');
    
        }
    }

    @IsTest
    static void shouldFail_WhenRetryGets5xxAgain() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(500, 'boom'));

            Test.startTest();
            new EmburseImportCallout(run.Id, 2).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('FAILED', result.Status__c, 'Second 5xx is final');
            Assert.isTrue(result.Error_Text__c.contains('after the retry'), 'Reason says the retry was used');
            Assert.areEqual(0, queued, 'No further job');
    
        }
    }

    @IsTest
    static void shouldFailWithoutRetry_WhenMuleAnswers4xxOtherThan409() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(401, '{"message":"bad key"}'));

            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('FAILED', result.Status__c, '401 is FAILED');
            Assert.areEqual('The import service returned HTTP 401.', result.Error_Text__c, 'Only the code is recorded, not the body');
            Assert.areEqual(0, queued, 'No retry for 4xx');
    
        }
    }

    @IsTest
    static void shouldFail_WhenCalloutTimesOut() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertQueuedRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(true));

            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('FAILED', result.Status__c, 'An exception gives FAILED');
            Assert.isTrue(result.Error_Text__c.contains('CalloutException'), 'Exception type recorded');
            Assert.areEqual(0, queued, 'A timeout is not retried');
    
        }
    }

    @IsTest
    static void shouldDoNothing_WhenRunIsNotQueuedAnymore() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertQueuedRun();
            run.Status__c = 'COMPLETED';
            update run;
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(202, '{"runId":"x"}'));

            Test.startTest();
            new EmburseImportCallout(run.Id, 1).execute(null);
            Test.stopTest();

            Assert.isTrue(EmburseImportTestDataFactory.capturedRequests.isEmpty(), 'A finished run is not started again');
            Assert.isNull(reload(run.Id).Run_Id__c, 'Nothing was written');
    
        }
    }
}
