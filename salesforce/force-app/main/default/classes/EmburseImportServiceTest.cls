/**
 * Tests of EmburseImportService (CRTN-234/245). Written locally; NOT executed (no org call was made).
 */
@IsTest
private class EmburseImportServiceTest {

    @TestSetup
    static void grantAccess() {
        EmburseImportTestDataFactory.grantRunnerAccess();
    }

    @IsTest
    static void shouldNormalizeIds_WhenMixedSeparatorsCaseAndDuplicates() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            String raw = ' pr0053897312, AB12\nab12;cd34 \t';

            // When
            List<String> ids = EmburseImportService.parseReportIds(raw);

            // Then
            Assert.areEqual(new List<String>{ 'PR0053897312', 'AB12', 'CD34' }, ids, 'Ids are trimmed, upper-cased and de-duplicated in order');
    
        }
    }

    @IsTest
    static void shouldThrow_WhenReportIdsEmpty() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            assertParseFails(null, 'at least one');
            assertParseFails('  , \n ', 'at least one');
    
        }
    }

    @IsTest
    static void shouldThrow_WhenReportIdHasNonAlphanumericCharacter() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            assertParseFails('PR0053897312, PR-12', 'letters and digits only');
            assertParseFails('PR 12 ?', 'letters and digits only');
    
        }
    }

    @IsTest
    static void shouldAcceptTwentyIdsAndRejectTwentyOne() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            List<String> twenty = new List<String>();
            for (Integer i = 1; i <= 20; i++) {
                twenty.add('PR' + i);
            }

            // When / Then
            Assert.areEqual(20, EmburseImportService.parseReportIds(String.join(twenty, ',')).size(), '20 ids are allowed');
            twenty.add('PR21');
            assertParseFails(String.join(twenty, ','), 'at most 20');
    
        }
    }

    @IsTest
    static void shouldParseFilterIds_WhenHyphenAndDotAllowedButSpaceSplits() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Assert.areEqual(new List<String>{ '91924', 'PRJ-1.A' }, EmburseImportService.parseFilterIds('91924 prj-1.a', 'Project keys'), 'Filter ids allow . _ -');
            Assert.isTrue(EmburseImportService.parseFilterIds(null, 'Project keys').isEmpty(), 'Blank filter gives an empty list');
            try {
                EmburseImportService.parseFilterIds('A$B', 'Employee ids');
                Assert.fail('Expected EmburseImportException');
            } catch (EmburseImportException e) {
                Assert.isTrue(e.getMessage().contains('Employee ids'), 'Message names the field');
            }
    
        }
    }

    @IsTest
    static void shouldBuildRequestJson_WithAllFieldsAndNoSecrets() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('QUEUED', 'MANUAL_BY_REPORT');
            run.Dry_Run__c = false;
            run.Report_Ids__c = 'PR1,PR2';
            run.Employee_Ids__c = 'E1';
            run.Requested_By__c = UserInfo.getUserId();
            run.Milestone_Keys__c = '65556_1,65556_2';
            run.Line_Statuses__c = 'Approved,Paid';

            // When
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(EmburseImportService.buildRequestJson(run));

            // Then
            Assert.areEqual('MANUAL_BY_REPORT', body.get('trigger'), 'trigger');
            Assert.areEqual((String) UserInfo.getUserId(), body.get('requestedBy'), 'requestedBy is the user id only');
            Assert.areEqual(false, body.get('dryRun'), 'dryRun');
            Assert.areEqual(90, body.get('lookbackDays'), 'lookbackDays');
            Assert.areEqual(2, ((List<Object>) body.get('reportIds')).size(), 'reportIds');
            Assert.areEqual('E1', ((List<Object>) body.get('employeeIds'))[0], 'employeeIds');
            Assert.isTrue(((List<Object>) body.get('projectKeys')).isEmpty(), 'projectKeys is an empty array, not null');
            Assert.areEqual(2, ((List<Object>) body.get('milestoneKeys')).size(), 'milestoneKeys');
            Assert.areEqual('Paid', ((List<Object>) body.get('lineStatuses'))[1], 'lineStatuses are sent as a list');
            Assert.areEqual(9, body.keySet().size(), 'Exactly the nine contract fields');
    
        }
    }

    @IsTest
    static void shouldStoreMilestonesAndStatuses_WhenCreatingRunWithTheLongSignature() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // When
            Emburse_Import_Run__c run = EmburseImportService.createRun(
                'MANUAL_BY_REPORT', false, 90, new List<String>{ 'PR1' }, null, null, new List<String>{ 'M_1', 'M_2' }, 'Approved,Paid'
            );

            // Then
            Assert.areEqual('M_1,M_2', run.Milestone_Keys__c, 'Milestone ids stored comma separated');
            Assert.areEqual('Approved,Paid', run.Line_Statuses__c, 'Line statuses stored');
        }
    }

    @IsTest
    static void shouldDefaultLineStatusesToApproved_WhenSettingsRecordHasNoValues() {
        EmburseImportService.Settings settings = new EmburseImportService.Settings();
        Assert.areEqual('Approved,Exported,Paid,Partially Paid', settings.scheduledLineStatuses, 'Scheduled default');
        Assert.areEqual('Approved,Exported,Paid,Partially Paid', settings.manualLineStatuses, 'Manual default');
        Assert.areEqual(false, settings.showDryRun, 'The Dry run button is off by default');
    }

    @IsTest
    static void shouldCreateRun_WhenCalledWithManualByReportValues() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // When
            Test.startTest();
            Emburse_Import_Run__c run = EmburseImportService.createRun(
                'MANUAL_BY_REPORT', true, 90, new List<String>{ 'PR1', 'PR2' }, new List<String>{ 'E1' }, null
            );
            Test.stopTest();

            // Then
            Assert.isNotNull(run.Name, 'Auto number name is loaded');
            Assert.areEqual('QUEUED', run.Status__c, 'New runs are QUEUED');
            Assert.areEqual('PR1,PR2', run.Report_Ids__c, 'Report ids are stored comma separated');
            Assert.areEqual(UserInfo.getUserId(), run.Requested_By__c, 'Requested by is the current user');
            Assert.isNull(run.Project_Keys__c, 'Empty filter is stored as blank');
    
        }
    }

    @IsTest
    static void shouldApplyRunReport_WhenMuleReportsCompletedWithErrors() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            run.Error_Text__c = 'old transient error';

            // When
            EmburseImportService.applyRunReport(run, EmburseImportTestDataFactory.reportJson('COMPLETED_WITH_ERRORS', true));

            // Then
            Assert.areEqual('COMPLETED_WITH_ERRORS', run.Status__c, 'Status copied');
            Assert.areEqual(10, run.Received__c.intValue(), 'received');
            Assert.areEqual(3, run.Created_Count__c.intValue(), 'created');
            Assert.areEqual(1, run.Updated_Count__c.intValue(), 'updated');
            Assert.areEqual(2, run.Skipped_Duplicate__c.intValue(), 'skippedDuplicate');
            Assert.areEqual(1, run.Adjusted__c.intValue(), 'adjusted');
            Assert.areEqual(1, run.Excluded__c.intValue(), 'excluded');
            Assert.areEqual(1, run.Rejected__c.intValue(), 'rejected');
            Assert.areEqual(1, run.Failed__c.intValue(), 'failed');
            Assert.isNull(run.Error_Text__c, 'A report without error clears the old error text');
            Assert.areEqual(Datetime.newInstanceGmt(2026, 11, 24, 15, 0, 0), run.Finished_At__c, 'finishedAt parsed');
            List<Object> exceptions = (List<Object>) JSON.deserializeUntyped(run.Exceptions_Json__c);
            Assert.areEqual(2, exceptions.size(), 'Exceptions stored as a JSON array');
            Assert.areEqual('NO_RESOURCE', ((Map<String, Object>) exceptions[0]).get('reason'), 'Exception reason kept');
    
        }
    }

    @IsTest
    static void shouldStoreFailedDays_WhenMuleReportListsThem() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            String body = '{"status":"COMPLETED_WITH_ERRORS","failedDays":["submitDate:2026-09-11","exportDate:2026-11-26"]}';

            // When
            EmburseImportService.applyRunReport(run, body);

            // Then
            Assert.areEqual(2, run.Failed_Days_Count__c.intValue(), 'Both skipped days are counted');
            Assert.areEqual('submitDate:2026-09-11\nexportDate:2026-11-26', run.Failed_Days__c, 'One skipped day per line');
        }
    }

    @IsTest
    static void shouldClearFailedDays_WhenMuleReportHasNone() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            run.Failed_Days__c = 'submitDate:2026-01-01';
            run.Failed_Days_Count__c = 1;

            // When
            EmburseImportService.applyRunReport(run, '{"status":"COMPLETED"}');

            // Then
            Assert.areEqual(0, run.Failed_Days_Count__c.intValue(), 'No skipped days after a clean report');
            Assert.isNull(run.Failed_Days__c, 'The old list is cleared');
        }
    }

    @IsTest
    static void shouldKeepStatusAndStoreError_WhenReportHasUnknownStatusAndErrorObject() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            String body = '{"status":"WEIRD","error":{"code":"APP:BOOM","message":"worker stopped"}}';

            // When
            EmburseImportService.applyRunReport(run, body);

            // Then
            Assert.areEqual('RUNNING', run.Status__c, 'A status Mule does not define is ignored');
            Assert.areEqual('APP:BOOM: worker stopped', run.Error_Text__c, 'Code and message of the Mule error');
    
        }
    }

    @IsTest
    static void shouldThrow_WhenRunReportIsNotAJsonObject() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            for (String body : new List<String>{ '<html>', '[1,2]', '' }) {
                try {
                    EmburseImportService.applyRunReport(run, body);
                    Assert.fail('Expected EmburseImportException for body: ' + body);
                } catch (EmburseImportException e) {
                    Assert.isTrue(e.getMessage().startsWith('The result report of the import'), 'Message explains the report is unusable');
                }
            }
    
        }
    }

    @IsTest
    static void shouldKeepExceptionsJsonValidAndWithinLimit_WhenReportIsHuge() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: about 190 KB of exception entries
            List<Object> items = new List<Object>();
            for (Integer i = 0; i < 2500; i++) {
                items.add(new Map<String, Object>{ 'lineKey' => 'LINE-' + i, 'outcome' => 'REJECTED', 'reason' => 'X'.repeat(60) });
            }

            // When
            String storedText = EmburseImportService.serializeExceptions(items);

            // Then
            Assert.isTrue(storedText.length() <= 131072, 'Stored text fits the field');
            List<Object> parsed = (List<Object>) JSON.deserializeUntyped(storedText);
            Assert.isTrue(parsed.size() > 0 && parsed.size() < 2500, 'Entries were dropped, not cut in the middle of JSON');
            Assert.areEqual('LINE-0', ((Map<String, Object>) parsed[0]).get('lineKey'), 'The oldest entries are kept');
    
        }
    }

    @IsTest
    static void shouldFindActiveRun_WhenQueuedOrRunningAndIgnoreStaleAndFinished() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c stale = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            Emburse_Import_Run__c done = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
            insert new List<Emburse_Import_Run__c>{ stale, done };
            Test.setCreatedDate(stale.Id, System.now().addHours(-7));

            // When / Then
            Assert.isNull(EmburseImportService.findActiveRunId(), 'A stuck run older than six hours and a completed run do not block');
            Emburse_Import_Run__c fresh = EmburseImportTestDataFactory.buildRun('QUEUED', 'MANUAL_STANDARD');
            insert fresh;
            Assert.areEqual(fresh.Id, EmburseImportService.findActiveRunId(), 'A fresh QUEUED run blocks');
    
        }
    }

    @IsTest
    static void shouldSendMailWithCountsOnly_WhenFinalStatusNeedsNotification() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, null, 'ops@example.com');
            Emburse_Import_Run__c run = EmburseImportService.createRun('SCHEDULED', true, 90, null, null, null);
            run.Status__c = 'FAILED';
            run.Received__c = 5;
            run.Error_Text__c = 'SECRET-LOOKING-TEXT';

            // When
            Test.startTest();
            Boolean sent = EmburseImportService.notifyIfNeeded(run);
            Integer invocations = Limits.getEmailInvocations();
            Test.stopTest();
            String body = EmburseImportService.buildNotification(run, 'ops@example.com').getPlainTextBody();

            // Then
            // 'sent' depends on the org email deliverability setting (a sandbox can refuse), so only the invocation is asserted.
            Assert.isNotNull(sent, 'notifyIfNeeded returned');
            Assert.areEqual(1, invocations, 'One email invocation');
            Assert.isTrue(body.contains('Received: 5'), 'Counts are in the body');
            Assert.isFalse(body.contains('SECRET-LOOKING-TEXT'), 'Error text is not in the mail');
    
        }
    }

    @IsTest
    static void shouldNotSendMail_WhenStatusIsCompletedOrNoRecipient() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, null, 'ops@example.com');
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
            Assert.isFalse(EmburseImportService.notifyIfNeeded(run), 'COMPLETED needs no mail');

            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, null, null);
            run.Status__c = 'FAILED';
            Assert.isFalse(EmburseImportService.notifyIfNeeded(run), 'No recipient, no mail');
            Assert.isFalse(EmburseImportService.notifyIfNeeded(null), 'Null run is ignored');
    
        }
    }

    @IsTest
    static void shouldBuildEndpoints_FromNamedCredentialAndPath() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            EmburseImportService.Settings settings = EmburseImportTestDataFactory.buildSettings(true, null, null);
            settings.mulePath = 'prc-expense-import/api/v1/expense-imports/';
            EmburseImportService.settingsOverride = settings;

            Assert.areEqual('callout:Mule_Integration_API/prc-expense-import/api/v1/expense-imports', EmburseImportService.runsEndpoint(), 'Path gets a leading slash and no trailing slash');
            Assert.areEqual('callout:Mule_Integration_API/prc-expense-import/api/v1/expense-imports/run%2F1', EmburseImportService.runEndpoint('run/1'), 'Run id is url-encoded');
    
        }
    }

    @IsTest
    static void shouldReturnDefaultSettings_WhenNoOverride() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            EmburseImportService.Settings settings = EmburseImportService.getSettings();
            Assert.isNotNull(settings.mulePath, 'A path is always available');
            Assert.isTrue(settings.maxPollAttempts >= 1, 'Poll limit is positive');
    
        }
    }

    private static void assertParseFails(String raw, String expectedFragment) {
        try {
            EmburseImportService.parseReportIds(raw);
            Assert.fail('Expected EmburseImportException for: ' + raw);
        } catch (EmburseImportException e) {
            Assert.isTrue(e.getMessage().contains(expectedFragment), 'Unexpected message: ' + e.getMessage());
        }
    }

    // start - CRTN-234/245 (2026-11-30): reasons and exception totals on the run record
    @IsTest
    static void shouldStoreReasonsAndTotals_WhenMuleReportHasThem() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            String body = '{"status":"COMPLETED","reasons":{"NOT_APPROVED":300,"TYPE_UNMAPPED":2},"exceptionsTotal":2,'
                + '"exceptions":[{"lineKey":"L1-1","outcome":"REJECTED","reason":"CERTINIA_REQUIRED_FIELD_MISSING","detail":"Amount is required"},'
                + '{"lineKey":"L2-1","outcome":"FAILED","reason":"UNABLE_TO_LOCK_ROW"}]}';

            // When
            EmburseImportService.applyRunReport(run, body);

            // Then
            Map<String, Object> summary = (Map<String, Object>) JSON.deserializeUntyped(run.Reasons_Json__c);
            Map<String, Object> reasons = (Map<String, Object>) summary.get('reasons');
            Assert.areEqual(300, (Integer) reasons.get('NOT_APPROVED'), 'The excluded lines are explained by reason');
            Assert.areEqual(2, (Integer) summary.get('exceptionsTotal'), 'Total of rejected and failed lines');
            Assert.areEqual(2, (Integer) summary.get('exceptionsStored'), 'Both exceptions were stored');
            Assert.areEqual(false, (Boolean) summary.get('exceptionsCut'), 'Nothing was cut');
            Assert.isTrue(run.Exceptions_Json__c.contains('Amount is required'), 'The error detail of a line is kept in the exceptions');
        }
    }

    @IsTest
    static void shouldFlagCutList_WhenExceptionsTotalExceedsWhatWasStored() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: the report says 1500 lines were rejected or failed but lists only two of them
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            String body = '{"status":"COMPLETED_WITH_ERRORS","exceptionsTotal":1500,'
                + '"exceptions":[{"lineKey":"A","outcome":"REJECTED"},{"lineKey":"B","outcome":"REJECTED"}]}';

            // When
            EmburseImportService.applyRunReport(run, body);

            // Then
            Map<String, Object> summary = (Map<String, Object>) JSON.deserializeUntyped(run.Reasons_Json__c);
            Assert.areEqual(1500, (Integer) summary.get('exceptionsTotal'), 'Total from the report');
            Assert.areEqual(2, (Integer) summary.get('exceptionsStored'), 'Stored count');
            Assert.areEqual(true, (Boolean) summary.get('exceptionsCut'), 'The list is marked as cut');
            Assert.isFalse(summary.containsKey('reasons'), 'No reasons key when the report has none');
        }
    }

    @IsTest
    static void shouldLeaveReasonsUntouched_WhenReportHasNoReasonKeys() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: an older Mule build that sends neither reasons nor exceptionsTotal
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('RUNNING', 'SCHEDULED');
            run.Reasons_Json__c = '{"kept":true}';

            // When
            EmburseImportService.applyRunReport(run, '{"status":"COMPLETED"}');

            // Then
            Assert.areEqual('{"kept":true}', run.Reasons_Json__c, 'Nothing is overwritten');
        }
    }
    // end - CRTN-234/245 (2026-11-30)
}
