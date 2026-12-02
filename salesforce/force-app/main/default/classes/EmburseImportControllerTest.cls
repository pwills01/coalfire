/**
 * Tests of EmburseImportController (CRTN-234/245). Written locally; NOT executed (no org call was made).
 * Permissions are checked through real permission set assignment: the Operator, the Admin and a user without
 * permission sets are created in @TestSetup (users and assignments are setup objects, so no mixed DML).
 * The Callout queueable that start methods enqueue runs at Test.stopTest(), so the HTTP mock is set first.
 */
@IsTest
private class EmburseImportControllerTest {

    @TestSetup
    static void setup() {
        EmburseImportTestDataFactory.createUsers();
    }

    private static void setAcceptingMock() {
        Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(202, '{"runId":"mule-run-1","status":"QUEUED"}'));
    }

    /** A well-formed Id with the key prefix of the Certinia expense report; no such record exists. */
    private static Id fakeExpenseReportId() {
        return Id.valueOf(Schema.pse__Expense_Report__c.SObjectType.getDescribe(SObjectDescribeOptions.DEFERRED).getKeyPrefix() + '000000000001');
    }

    /** Calls one controller method with sample arguments and returns the error message, or null when it succeeded. */
    private static String callAndGetError(String operation) {
        try {
            if (operation == 'standard') {
                EmburseImportController.startStandardRun(false);
            } else if (operation == 'byReport') {
                EmburseImportController.startRunByReportIds('PR1', null, null, null, false);
            } else if (operation == 'expenseReport') {
                EmburseImportController.startRunForExpenseReport(fakeExpenseReportId());
            } else if (operation == 'getRun') {
                EmburseImportController.getRun(null);
            } else if (operation == 'history') {
                EmburseImportController.getHistory(20);
            } else if (operation == 'settings') {
                EmburseImportController.getSettings();
            } else if (operation == 'reschedule') {
                EmburseImportController.rescheduleJob(10, 0, null, false);
            }
            return null;
        } catch (AuraHandledException e) {
            return e.getMessage();
        }
    }

    @IsTest
    static void shouldRefuseEveryMethod_WhenUserHasNoPermission() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.NONE_ALIAS)) {
                for (String operation : new List<String>{ 'standard', 'byReport', 'expenseReport', 'getRun', 'history', 'settings', 'reschedule' }) {
                    String message = callAndGetError(operation);
                    Assert.isNotNull(message, operation + ' must be refused');
                    Assert.isTrue(message.contains('permission'), operation + ' gives a permission message: ' + message);
                }
            }
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'A refused call creates no Run');
    
        }
    }

    @IsTest
    static void shouldRefuseAdminMethod_WhenUserIsOnlyOperator() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                String message = callAndGetError('reschedule');
                Assert.isNotNull(message, 'Operator cannot reschedule');
                Assert.isTrue(message.contains('Emburse Certinia Integration'), 'Message names the permission set that exists: ' + message);
                Assert.isNull(callAndGetError('settings'), 'Operator can read settings');
            }
    
        }
    }

    @IsTest
    static void shouldQueueManualStandardRun_WhenOperatorStartsRun() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            setAcceptingMock();
            EmburseImportController.RunDto dto;

            // When
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                Test.startTest();
                dto = EmburseImportController.startStandardRun(false);
                Assert.areEqual(1, Limits.getQueueableJobs(), 'The callout queueable is enqueued');
                Test.stopTest();
            }

            // Then
            Assert.areEqual('MANUAL_STANDARD', dto.triggerType, 'Trigger');
            Assert.areEqual('QUEUED', dto.status, 'Status');
            Assert.areEqual(false, dto.dryRun, 'Real run as requested');
            Assert.isNotNull(dto.name, 'Run number returned');
            Emburse_Import_Run__c stored = [SELECT Run_Id__c, Requested_By__c FROM Emburse_Import_Run__c WHERE Id = :dto.recordId];
            Assert.areEqual('mule-run-1', stored.Run_Id__c, 'The queueable stored the Mule run id');
            Assert.areEqual(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS).Id, stored.Requested_By__c, 'Requested by is the operator');
    
        }
    }

    @IsTest
    static void shouldUseDefaultDryRun_WhenDryRunArgumentIsNull() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            setAcceptingMock();
            EmburseImportController.RunDto dto;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                Test.startTest();
                dto = EmburseImportController.startStandardRun(null);
                Test.stopTest();
            }
            Assert.areEqual(false, dto.dryRun, 'Null means a normal import while the Dry run button is hidden');
    
        }
    }

    @IsTest
    static void shouldRefuseDryRun_WhenShowDryRunIsOff() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: the Dry run button is hidden (default setting)
            EmburseImportService.Settings hidden = EmburseImportTestDataFactory.buildSettings(false, null, null);
            hidden.showDryRun = false;
            EmburseImportService.settingsOverride = hidden;

            // When
            String standardError;
            String byReportError;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                try {
                    EmburseImportController.startStandardRun(true);
                } catch (AuraHandledException e) {
                    standardError = e.getMessage();
                }
                try {
                    EmburseImportController.startRunByReportIds('PR1', null, null, null, true);
                } catch (AuraHandledException e) {
                    byReportError = e.getMessage();
                }
            }

            // Then
            Assert.isNotNull(standardError, 'A dry run is refused when the setting is off');
            Assert.isTrue(standardError.contains('Dry runs are not available'), 'Message: ' + standardError);
            Assert.isNotNull(byReportError, 'A dry run by report is refused too');
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'A refused call creates no Run');
        }
    }

    @IsTest
    static void shouldAllowDryRunAndStoreManualLineStatuses_WhenShowDryRunIsOn() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            setAcceptingMock();
            EmburseImportService.Settings visible = EmburseImportTestDataFactory.buildSettings(false, null, null);
            visible.showDryRun = true;
            visible.manualLineStatuses = 'Approved,Paid';
            EmburseImportService.settingsOverride = visible;
            EmburseImportController.RunDto dto;

            // When
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                Test.startTest();
                dto = EmburseImportController.startStandardRun(true);
                Test.stopTest();
            }

            // Then
            Assert.areEqual(true, dto.dryRun, 'Dry run allowed while the setting is on');
            Assert.areEqual('Approved,Paid', dto.lineStatuses, 'The manual line statuses of the setting are stored on the run');
            Assert.isTrue(EmburseImportController.getSettings() != null, 'Settings readable');
        }
    }

    @IsTest
    static void shouldReturnShowDryRunAndStatuses_WhenReadingSettings() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            EmburseImportService.Settings custom = EmburseImportTestDataFactory.buildSettings(false, null, null);
            custom.showDryRun = false;
            custom.manualLineStatuses = 'Approved,Paid';
            custom.scheduledLineStatuses = 'Approved';
            EmburseImportService.settingsOverride = custom;

            // When
            EmburseImportController.SettingsDto dto;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                dto = EmburseImportController.getSettings();
            }

            // Then
            Assert.areEqual(false, dto.showDryRun, 'Dry run button hidden');
            Assert.areEqual('Approved,Paid', dto.manualLineStatuses, 'Manual statuses for the console text');
            Assert.areEqual('Approved', dto.scheduledLineStatuses, 'Scheduled statuses');
        }
    }

    @IsTest
    static void shouldReadEmburseReportId_WhenKeyIsPlainOrSplit() {
        Assert.areEqual('PR0053897312', EmburseImportController.resolveEmburseReportId('PR0053897312'), 'Plain key');
        Assert.areEqual('PR0053897312', EmburseImportController.resolveEmburseReportId(' PR0053897312-65556_2 '), 'Split key keeps the part before the first hyphen');
    }

    @IsTest
    static void shouldRefuseExpenseReportWithoutEmburseId_WhenKeyIsBlank() {
        try {
            EmburseImportController.resolveEmburseReportId('  ');
            Assert.fail('Expected EmburseImportException');
        } catch (EmburseImportException e) {
            Assert.isTrue(e.getMessage().contains('not created by the Emburse import'), 'Message: ' + e.getMessage());
        }
    }

    @IsTest
    static void shouldRefuseUnknownExpenseReport_WhenOperatorUsesTheQuickAction() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // When: a well-formed report Id that does not exist
            String message;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                message = callAndGetError('expenseReport');
            }

            // Then
            Assert.isNotNull(message, 'An unknown or unreadable report is refused');
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'No Run is created');
        }
    }

    @IsTest
    static void shouldRefuseSecondRun_WhenARunIsQueuedOrRunning() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            EmburseImportTestDataFactory.insertRuns(1, 'RUNNING');

            // When
            String message;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                message = callAndGetError('standard');
            }

            // Then
            Assert.isNotNull(message, 'Second run refused');
            Assert.isTrue(message.contains('already in progress'), 'Message: ' + message);
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Import_Run__c], 'No second Run created');
    
        }
    }

    @IsTest
    static void shouldNormalizeAndStoreIds_WhenStartingRunByReportIds() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            setAcceptingMock();
            EmburseImportController.RunDto dto;

            // When
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                Test.startTest();
                dto = EmburseImportController.startRunByReportIds(' pr0053897312,\nab12 pr0053897312', 'e1, e2', ' 91924 ', ' 65556_1, 65556_2 ', null);
                Test.stopTest();
            }

            // Then
            Assert.areEqual('MANUAL_BY_REPORT', dto.triggerType, 'Trigger');
            Assert.areEqual('PR0053897312,AB12', dto.reportIds, 'Trimmed, upper-cased, de-duplicated');
            Assert.areEqual('E1,E2', dto.employeeIds, 'Employee ids normalized');
            Assert.areEqual('91924', dto.projectKeys, 'Project keys normalized');
            Assert.areEqual('65556_1,65556_2', dto.milestoneKeys, 'Milestone ids normalized');
    
        }
    }

    @IsTest
    static void shouldRejectRequest_WhenReportIdsAreInvalid() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                assertByReportError(null, 'at least one');
                assertByReportError('PR-1', 'letters and digits only');
                assertByReportError(String.join(new List<String>{ 'A1', 'A2', 'A3', 'A4', 'A5', 'A6', 'A7', 'A8', 'A9', 'B1', 'B2', 'B3', 'B4', 'B5', 'B6', 'B7', 'B8', 'B9', 'C1', 'C2', 'C3' }, ','), 'at most 20');
            }
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'Invalid input creates no Run');
    
        }
    }

    @IsTest
    static void shouldReturnRunWithExceptions_WhenOperatorReadsRun() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED_WITH_ERRORS', 'SCHEDULED');
            run.Exceptions_Json__c = '[{"lineKey":"L1-1","outcome":"REJECTED","reason":"NO_RESOURCE"}]';
            run.Rejected__c = 1;
            insert run;

            // When
            EmburseImportController.RunDto byId;
            EmburseImportController.RunDto latest;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                byId = EmburseImportController.getRun(run.Id);
                latest = EmburseImportController.getRun(null);
            }

            // Then
            Assert.areEqual(run.Id, byId.recordId, 'Run read by Id');
            Assert.areEqual(1, byId.rejected, 'Counts returned as Integer');
            Assert.isTrue(byId.exceptionsJson.contains('NO_RESOURCE'), 'Exceptions JSON returned');
            Assert.isTrue(byId.isTerminal, 'Terminal flag set');
            Assert.areEqual(run.Id, latest.recordId, 'A blank id returns the newest Run');
    
        }
    }

    @IsTest
    static void shouldFail_WhenRunIdIsInvalidWrongTypeOrDeleted() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
            insert run;
            Id deletedId = run.Id;
            delete run;

            // When / Then
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                for (String candidate : new List<String>{ 'not-an-id', String.valueOf(UserInfo.getUserId()), String.valueOf(deletedId) }) {
                    try {
                        EmburseImportController.getRun(candidate);
                        Assert.fail('Expected AuraHandledException for ' + candidate);
                    } catch (AuraHandledException e) {
                        Assert.areEqual('Run not found or not accessible.', e.getMessage(), 'Same safe message for ' + candidate);
                    }
                }
            }
    
        }
    }

    @IsTest
    static void shouldCapHistoryAtFifty_WhenMoreRunsExist() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: 251 rows cross the 200-record batch boundary
            EmburseImportTestDataFactory.insertRuns(251, 'COMPLETED');

            // When
            List<EmburseImportController.RunDto> large;
            List<EmburseImportController.RunDto> defaults;
            List<EmburseImportController.RunDto> one;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                large = EmburseImportController.getHistory(1000);
                defaults = EmburseImportController.getHistory(null);
                one = EmburseImportController.getHistory(0);
            }

            // Then
            Assert.areEqual(50, large.size(), 'Maximum 50 rows');
            Assert.areEqual(20, defaults.size(), 'Default 20 rows');
            Assert.areEqual(1, one.size(), 'Minimum 1 row');
            Assert.isNull(large[0].exceptionsJson, 'History rows do not carry the exceptions JSON');
    
        }
    }

    @IsTest
    static void shouldHideNotifyEmailFromOperatorButShowToAdmin_WhenReadingSettings() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, 'MON,TUE', 'ops@example.com');
            // The org may hold the real scheduled job; aborting it here is rolled back when the test ends.
            EmburseImportScheduler.unschedule();
            EmburseImportController.SettingsDto asOperator;
            EmburseImportController.SettingsDto asAdmin;

            // When
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                asOperator = EmburseImportController.getSettings();
            }
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.ADMIN_ALIAS)) {
                asAdmin = EmburseImportController.getSettings();
            }

            // Then
            Assert.isFalse(asOperator.isAdmin, 'Operator is not admin');
            Assert.isNull(asOperator.notifyEmail, 'Operator does not see the address');
            Assert.isTrue(asAdmin.isAdmin, 'Admin permission set grants the admin custom permission');
            Assert.areEqual('ops@example.com', asAdmin.notifyEmail, 'Admin sees the address');
            Assert.areEqual('MON,TUE', asAdmin.daysOfWeek, 'Days from the setting');
            Assert.areEqual(20, asAdmin.maxReportIds, 'Id limit for the UI');
            Assert.isFalse(asAdmin.jobScheduled, 'No job scheduled yet');
            Assert.isNotNull(asAdmin.isSandbox, 'Environment flag present');
    
        }
    }

    @IsTest
    static void shouldScheduleAndUnschedule_WhenAdminReschedules() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.ADMIN_ALIAS)) {
                Test.startTest();
                EmburseImportController.SettingsDto scheduled = EmburseImportController.rescheduleJob(10, 0, 'MON,TUE', true);
                Assert.isTrue(scheduled.jobScheduled, 'Job scheduled');
                Assert.isNotNull(scheduled.nextFireTime, 'Next fire time returned');
                Assert.areEqual(10, scheduled.scheduledHour, 'Hour read back from the job');
                Assert.areEqual(0, scheduled.scheduledMinute, 'Minute read back from the job');
                Assert.areEqual('MON,TUE', scheduled.scheduledDays, 'Days read back from the job');
                Assert.areEqual(UserInfo.getTimeZone().getID(), scheduled.scheduledTimeZone, 'Job time zone is the scheduling user zone');

                EmburseImportController.SettingsDto unscheduled = EmburseImportController.rescheduleJob(10, 0, 'MON,TUE', false);
                Assert.isFalse(unscheduled.jobScheduled, 'Job aborted when disabled');

                try {
                    EmburseImportController.rescheduleJob(25, 0, null, true);
                    Assert.fail('Expected AuraHandledException');
                } catch (AuraHandledException e) {
                    Assert.isTrue(e.getMessage().contains('Hour'), 'Invalid hour explained: ' + e.getMessage());
                }
                Test.stopTest();
            }
    
        }
    }

    @IsTest
    static void shouldQueueStandardRunWithOwnerFilter_WhenReportIdsAreBlank() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            setAcceptingMock();
            EmburseImportController.RunDto dto;

            // When
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                Test.startTest();
                dto = EmburseImportController.startRunByReportIds(null, '201016', null, null, false);
                Test.stopTest();
            }

            // Then
            Assert.areEqual('MANUAL_STANDARD', dto.triggerType, 'Blank report ids give a standard run over the look-back window');
            Assert.isNull(dto.reportIds, 'No report ids are stored');
            Assert.areEqual('201016', dto.employeeIds, 'The report owner filter is kept');
        }
    }

    @IsTest
    static void shouldRefuseRun_WhenNoFilterIsGiven() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                // Given: blank report ids, blank owner and blank project numbers
                // When / Then
                try {
                    EmburseImportController.startRunByReportIds('  ', '', ' ', null, false);
                    Assert.fail('Expected AuraHandledException when no filter is given');
                } catch (AuraHandledException e) {
                    Assert.isTrue(e.getMessage().contains('at least one filter'), 'Filter message: ' + e.getMessage());
                }
            }
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'A refused request creates no Run');
        }
    }

    @IsTest
    static void shouldKeepByReportRun_WhenReportIdsAreGivenWithAnOwnerFilter() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            setAcceptingMock();
            EmburseImportController.RunDto dto;

            // When
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                Test.startTest();
                dto = EmburseImportController.startRunByReportIds('PR1', '201016', null, null, false);
                Test.stopTest();
            }

            // Then
            Assert.areEqual('MANUAL_BY_REPORT', dto.triggerType, 'Report ids keep the by-report run');
            Assert.areEqual('PR1', dto.reportIds, 'The report id is stored');
            Assert.areEqual('201016', dto.employeeIds, 'The owner filter applies to the by-report run too');
        }
    }

    private static void assertByReportError(String ids, String expectedFragment) {
        try {
            EmburseImportController.startRunByReportIds(ids, null, null, null, true);
            Assert.fail('Expected AuraHandledException for: ' + ids);
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().contains(expectedFragment), 'Unexpected message: ' + e.getMessage());
        }
    }

    // start - CRTN-234/245 (2026-11-30): how long a run took
    @IsTest
    static void shouldReturnDurationSeconds_WhenRunHasStartedAndFinishedTimes() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: a run that took 75 seconds
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
            run.Started_At__c = Datetime.newInstanceGmt(2026, 11, 30, 15, 0, 0);
            run.Finished_At__c = Datetime.newInstanceGmt(2026, 11, 30, 15, 1, 15);
            insert run;

            // When
            List<EmburseImportController.RunDto> history;
            EmburseImportController.RunDto single;
            System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.OPERATOR_ALIAS)) {
                history = EmburseImportController.getHistory(50);
                single = EmburseImportController.getRun(run.Id);
            }

            // Then
            Integer found = 0;
            for (EmburseImportController.RunDto row : history) {
                if (row.recordId == run.Id) {
                    found++;
                    Assert.areEqual(75, row.durationSeconds, 'History row carries the duration');
                }
            }
            Assert.areEqual(1, found, 'The run is in the history');
            Assert.areEqual(75, single.durationSeconds, 'getRun carries the duration');
        }
    }
    // end - CRTN-234/245 (2026-11-30)
}
