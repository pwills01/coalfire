/**
 * Tests of EmburseImportPoller (CRTN-234/245) with HttpCalloutMock. Written locally; NOT executed (no org call was made).
 * Settings are overridden so that Max_Poll_Attempts__c is 3 and the notification address is known.
 */
@IsTest
private class EmburseImportPollerTest {

    @TestSetup
    static void grantAccess() {
        EmburseImportTestDataFactory.grantRunnerAccess();
    }

    private static Emburse_Import_Run__c insertPolledRun() {
        Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('QUEUED', 'SCHEDULED');
        run.Run_Id__c = 'mule-run-1';
        insert run;
        EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, null, 'ops@example.com');
        EmburseImportTestDataFactory.capturedRequests = new List<HttpRequest>();
        return run;
    }

    private static Emburse_Import_Run__c reload(Id runId) {
        return [
            SELECT Status__c, Poll_Attempts__c, Received__c, Created_Count__c, Failed__c, Adjusted__c,
                   Exceptions_Json__c, Error_Text__c, Finished_At__c
            FROM Emburse_Import_Run__c WHERE Id = :runId
        ];
    }

    private static void setMock(Integer status, String body) {
        Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(status, body));
    }

    @IsTest
    static void shouldCopyCountsAndExceptionsAndNotify_WhenRunCompletedWithErrors() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(200, EmburseImportTestDataFactory.reportJson('COMPLETED_WITH_ERRORS', true));

            // When
            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer mails = Limits.getEmailInvocations();
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            // Then
            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('COMPLETED_WITH_ERRORS', result.Status__c, 'Final status copied');
            Assert.areEqual(10, result.Received__c.intValue(), 'received');
            Assert.areEqual(3, result.Created_Count__c.intValue(), 'created');
            Assert.areEqual(1, result.Adjusted__c.intValue(), 'adjusted');
            Assert.areEqual(1, result.Failed__c.intValue(), 'failed');
            Assert.areEqual(2, ((List<Object>) JSON.deserializeUntyped(result.Exceptions_Json__c)).size(), 'Exceptions copied');
            Assert.isNotNull(result.Finished_At__c, 'Finish time set');
            Assert.areEqual(1, result.Poll_Attempts__c.intValue(), 'Poll attempt counted');
            Assert.areEqual(1, mails, 'Failure notification sent for COMPLETED_WITH_ERRORS');
            Assert.areEqual(0, queued, 'No further poll after a final status');
    
        }
    }

    @IsTest
    static void shouldCallGetOnRunEndpointWithoutApimHeader_WhenPolling() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(200, EmburseImportTestDataFactory.reportJson('COMPLETED', false));

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Test.stopTest();

            Assert.areEqual(1, EmburseImportTestDataFactory.capturedRequests.size(), 'One GET');
            HttpRequest request = EmburseImportTestDataFactory.capturedRequests[0];
            Assert.areEqual('GET', request.getMethod(), 'GET');
            Assert.areEqual('callout:Mule_Integration_API/prc-expense-import/api/v1/expense-imports/mule-run-1', request.getEndpoint(), 'Run id appended to the configured path');
            Assert.isNull(request.getHeader('X-APIM-ID'), 'The secret header comes from the External Credential, never from code');
    
        }
    }

    @IsTest
    static void shouldNotNotify_WhenRunCompletedCleanly() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(200, EmburseImportTestDataFactory.reportJson('COMPLETED', false));

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer mails = Limits.getEmailInvocations();
            Test.stopTest();

            Assert.areEqual('COMPLETED', reload(run.Id).Status__c, 'COMPLETED copied');
            Assert.areEqual(0, mails, 'No mail for a clean run');
    
        }
    }

    @IsTest
    static void shouldReEnqueueItself_WhenRunStillRunning() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(200, '{"runId":"mule-run-1","status":"RUNNING","counts":{"received":4}}');

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Integer mails = Limits.getEmailInvocations();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('RUNNING', result.Status__c, 'Interim status copied');
            Assert.areEqual(4, result.Received__c.intValue(), 'Interim counts copied');
            Assert.isNull(result.Finished_At__c, 'Not finished');
            Assert.areEqual(1, queued, 'The poller enqueues the next poll');
            Assert.areEqual(0, mails, 'No mail while running');
    
        }
    }

    @IsTest
    static void shouldMarkUnknownAndNotify_WhenMaxPollAttemptsReachedWithoutFinalStatus() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: Max_Poll_Attempts__c is 3 in the test settings
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(200, '{"runId":"mule-run-1","status":"RUNNING"}');

            // When
            Test.startTest();
            new EmburseImportPoller(run.Id, 3).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Integer mails = Limits.getEmailInvocations();
            Test.stopTest();

            // Then
            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('UNKNOWN', result.Status__c, 'Polling gives up with UNKNOWN');
            Assert.isTrue(result.Error_Text__c.contains('3 polls'), 'Error text names the number of polls');
            Assert.areEqual(0, queued, 'No further poll');
            Assert.areEqual(1, mails, 'UNKNOWN is notified');
    
        }
    }

    @IsTest
    static void shouldMarkUnknownAtOnce_WhenMuleAnswers404() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(404, '{"code":"APP:NOT_FOUND"}');

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('UNKNOWN', result.Status__c, 'An unknown run id will not appear later');
            Assert.isTrue(result.Error_Text__c.contains('HTTP 404'), 'Status code recorded');
            Assert.areEqual(0, queued, 'No further poll');
    
        }
    }

    @IsTest
    static void shouldKeepPolling_WhenMuleAnswers5xx() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(502, 'bad gateway');

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Emburse_Import_Run__c result = reload(run.Id);
            Assert.areEqual('QUEUED', result.Status__c, 'Status unchanged');
            Assert.isTrue(result.Error_Text__c.contains('HTTP 502'), 'Transient error recorded');
            Assert.areEqual(1, queued, 'Polling continues');
    
        }
    }

    @IsTest
    static void shouldKeepPolling_WhenCalloutTimesOut() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(true));

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Assert.isTrue(reload(run.Id).Error_Text__c.startsWith('Poll failed'), 'Exception recorded as a transient error');
            Assert.areEqual(1, queued, 'Polling continues');
    
        }
    }

    @IsTest
    static void shouldKeepPolling_WhenReportBodyIsUnreadable() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertPolledRun();
            setMock(200, '<html>not json</html>');

            Test.startTest();
            new EmburseImportPoller(run.Id, 1).execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            Assert.isTrue(reload(run.Id).Error_Text__c.startsWith('The result report of the import'), 'Unreadable report recorded');
            Assert.areEqual(1, queued, 'Polling continues');
    
        }
    }

    @IsTest
    static void shouldDoNothing_WhenRunHasNoMuleRunIdOrIsFinal() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: one Run without Mule run id, one already final
            Emburse_Import_Run__c noId = EmburseImportTestDataFactory.buildRun('QUEUED', 'SCHEDULED');
            Emburse_Import_Run__c done = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
            done.Run_Id__c = 'mule-run-2';
            insert new List<Emburse_Import_Run__c>{ noId, done };
            EmburseImportTestDataFactory.capturedRequests = new List<HttpRequest>();
            setMock(200, EmburseImportTestDataFactory.reportJson('FAILED', false));

            // When
            Test.startTest();
            new EmburseImportPoller(noId.Id, 1).execute(null);
            new EmburseImportPoller(done.Id, 1).execute(null);
            Test.stopTest();

            // Then
            Assert.isTrue(EmburseImportTestDataFactory.capturedRequests.isEmpty(), 'No callout for either Run');
            Assert.areEqual('COMPLETED', reload(done.Id).Status__c, 'A final Run is not changed');
    
        }
    }
}
