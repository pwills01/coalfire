/**
 * Tests of EmburseProjectSyncController (CRTN-265/246): permission checks per method, the milestone list (paging,
 * filters, revenue-only list), starting a sync (setting-driven dry run, validation, active run), retries, run and item reads.
 *
 * Users come from @TestSetup (EmburseProjectSyncTestDataFactory.createUsers): operator (Run permission), admin (Run and
 * Admin permissions) and a user without permissions. Test data is created before System.runAs so that the data setup
 * does not depend on the test users' object access. These tests need the META stream metadata (objects, fields and
 * the custom permissions) and, for the users that read Certinia PSA milestones, a free PSA package license.
 */
@IsTest
private with sharing class EmburseProjectSyncControllerTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.createUsers();
    }

    private static User admin() {
        return EmburseProjectSyncTestDataFactory.getUser(EmburseProjectSyncTestDataFactory.ADMIN_ALIAS);
    }

    private static User operator() {
        return EmburseProjectSyncTestDataFactory.getUser(EmburseProjectSyncTestDataFactory.OPERATOR_ALIAS);
    }

    private static User noAccess() {
        return EmburseProjectSyncTestDataFactory.getUser(EmburseProjectSyncTestDataFactory.NONE_ALIAS);
    }

    private static void givenSettings(Boolean defaultDryRun) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(true, null, 'ops@example.com');
        settings.defaultDryRun = defaultDryRun;
        settings.maxMilestonesPerRun = 200;
        EmburseProjectSyncService.settingsOverride = settings;
    }

    private static List<String> idsOf(List<pse__Milestone__c> milestones) {
        List<String> ids = new List<String>();
        for (pse__Milestone__c milestone : milestones) {
            ids.add(String.valueOf(milestone.Id));
        }
        return ids;
    }

    /** Runs the call and returns the message of the AuraHandledException, or null when nothing was thrown. */
    private static String messageOfFailedStart(User user, List<String> ids) {
        String message;
        System.runAs(user) {
            try {
                EmburseProjectSyncController.startSyncForMilestones(ids);
            } catch (AuraHandledException e) {
                message = e.getMessage();
            }
        }
        return message;
    }

    // ---------------------------------------------------------------- permission checks

    private static void assertDenied(String methodName) {
        String message;
        System.runAs(noAccess()) {
            try {
                if (methodName == 'getSettings') {
                    EmburseProjectSyncController.getSettings();
                } else if (methodName == 'getMilestones') {
                    EmburseProjectSyncController.getMilestones(null, null, null, null, null);
                } else if (methodName == 'getRun') {
                    EmburseProjectSyncController.getRun(null);
                } else if (methodName == 'getHistory') {
                    EmburseProjectSyncController.getHistory(null);
                } else if (methodName == 'getRunItems') {
                    EmburseProjectSyncController.getRunItems(null, null);
                } else if (methodName == 'startSyncForMilestones') {
                    EmburseProjectSyncController.startSyncForMilestones(new List<String>());
                } else if (methodName == 'startSyncForMilestone') {
                    EmburseProjectSyncController.startSyncForMilestone(null);
                } else if (methodName == 'retryRun') {
                    EmburseProjectSyncController.retryRun(null);
                } else if (methodName == 'retryMilestones') {
                    EmburseProjectSyncController.retryMilestones(new List<String>());
                }
                Assert.fail(methodName + ' must refuse a user without permission');
            } catch (AuraHandledException e) {
                message = e.getMessage();
            }
        }
        Assert.isTrue(message.contains('do not have permission'), methodName + ' gives the permission message, got: ' + message);
    }

    @IsTest static void shouldRefuseGetSettings_WhenUserHasNoPermission() { assertDenied('getSettings'); }
    @IsTest static void shouldRefuseGetMilestones_WhenUserHasNoPermission() { assertDenied('getMilestones'); }
    @IsTest static void shouldRefuseGetRun_WhenUserHasNoPermission() { assertDenied('getRun'); }
    @IsTest static void shouldRefuseGetHistory_WhenUserHasNoPermission() { assertDenied('getHistory'); }
    @IsTest static void shouldRefuseGetRunItems_WhenUserHasNoPermission() { assertDenied('getRunItems'); }
    @IsTest static void shouldRefuseStartSync_WhenUserHasNoPermission() { assertDenied('startSyncForMilestones'); }
    @IsTest static void shouldRefuseStartSyncForOne_WhenUserHasNoPermission() { assertDenied('startSyncForMilestone'); }
    @IsTest static void shouldRefuseRetryRun_WhenUserHasNoPermission() { assertDenied('retryRun'); }
    @IsTest static void shouldRefuseRetryMilestones_WhenUserHasNoPermission() { assertDenied('retryMilestones'); }

    // ---------------------------------------------------------------- settings

    @IsTest
    static void shouldReturnNotifyEmailOnlyToAdmin_WhenReadingSettings() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            EmburseProjectSyncController.SettingsDto asAdmin;
            EmburseProjectSyncController.SettingsDto asOperator;

            System.runAs(admin()) {
                asAdmin = EmburseProjectSyncController.getSettings();
            }
            System.runAs(operator()) {
                asOperator = EmburseProjectSyncController.getSettings();
            }

            Assert.isTrue(asAdmin.isAdmin, 'Admin flag');
            Assert.areEqual('ops@example.com', asAdmin.notifyEmail, 'Admin sees the address');
            Assert.isFalse(asOperator.isAdmin, 'Operator is not an admin');
            Assert.isNull(asOperator.notifyEmail, 'Operator does not see the address');
            Assert.areEqual(200, asAdmin.maxMilestones, 'Maximum');
            Assert.isFalse(asAdmin.jobScheduled, 'No scheduled job in a test');
        }
    }

    @IsTest
    static void shouldShowScheduledJob_WhenDailyJobExists() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(false);
            // Disabled: the job that fires at the end of the test does nothing.
            EmburseProjectSyncService.Settings disabled = EmburseProjectSyncService.getSettings();
            disabled.enabled = false;
            EmburseProjectSyncScheduler.schedule(5, 0);
            EmburseProjectSyncController.SettingsDto dto;

            System.runAs(admin()) {
                dto = EmburseProjectSyncController.getSettings();
            }

            Assert.isTrue(dto.jobScheduled, 'Job found');
            Assert.isNotNull(dto.nextFireTime, 'Next fire time');
            Assert.isTrue(dto.scheduleText.startsWith('Daily at 05:00'), 'Schedule text, got: ' + dto.scheduleText);
        }
    }

    // ---------------------------------------------------------------- milestone list

    /** The list shows only milestones that did not sync, so the fixtures get a status first. */
    private static void markAllMilestones(String syncStatus) {
        List<pse__Milestone__c> all = [SELECT Id FROM pse__Milestone__c];
        for (pse__Milestone__c milestone : all) {
            milestone.Emburse_Allocation_Sync_Status__c = syncStatus;
        }
        update all;
    }

    @IsTest
    static void shouldPageAndCountMilestones_WhenMoreThanOnePageExists() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(251);
            Assert.areEqual(251, milestones.size(), 'Fixture size');
            markAllMilestones('Failed');
            EmburseProjectSyncController.MilestonePageDto first;
            EmburseProjectSyncController.MilestonePageDto last;

            System.runAs(admin()) {
                first = EmburseProjectSyncController.getMilestones(null, null, null, 100, 1);
                last = EmburseProjectSyncController.getMilestones(null, null, 'ALL', 100, 3);
            }

            Assert.areEqual(251, first.total, 'Total matches');
            Assert.areEqual(100, first.rows.size(), 'Full page');
            Assert.areEqual(51, last.rows.size(), 'Remainder on the last page');
            Assert.areEqual(3, last.pageNumber, 'Page number echoed');
        }
    }

    @IsTest
    static void shouldClampPaging_WhenSizeAndPageAreOutOfRange() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncTestDataFactory.insertMilestones(2);
            EmburseProjectSyncController.MilestonePageDto page;

            System.runAs(admin()) {
                page = EmburseProjectSyncController.getMilestones(null, null, null, 1000, 0);
            }

            Assert.areEqual(100, page.pageSize, 'Page size is limited to 100');
            Assert.areEqual(1, page.pageNumber, 'Page numbers start at 1');
        }
    }

    @IsTest
    static void shouldListOnlyRevenueMilestones_WhenSuffixSettingIsSet() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(false);
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            List<pse__Milestone__c> revenue = EmburseProjectSyncTestDataFactory.insertMilestones(project, 2);
            EmburseProjectSyncTestDataFactory.insertMilestonesNamed(project, 1, ' Planning Milestone');
            markAllMilestones('Failed');
            EmburseProjectSyncController.MilestonePageDto revenueOnly;
            EmburseProjectSyncController.MilestonePageDto noRule;

            System.runAs(admin()) {
                revenueOnly = EmburseProjectSyncController.getMilestones(null, null, null, 25, 1);
                EmburseProjectSyncService.Settings open = EmburseProjectSyncService.getSettings();
                open.revenueMilestoneSuffix = '';
                noRule = EmburseProjectSyncController.getMilestones(null, null, null, 25, 1);
            }

            Assert.areEqual(2, revenueOnly.total, 'Only the revenue milestones are listed');
            Assert.areEqual(
                new Set<Id>{ revenue[0].Id, revenue[1].Id },
                new Set<Id>{ revenueOnly.rows[0].milestoneId, revenueOnly.rows[1].milestoneId },
                'The listed rows are the revenue milestones'
            );
            Assert.areEqual(3, noRule.total, 'A blank suffix setting lists every milestone');
        }
    }

    @IsTest
    static void shouldShowCustomerAndAllowSync_WhenListingMilestones() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(false);
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            EmburseProjectSyncTestDataFactory.insertMilestones(project, 1);
            markAllMilestones('Held');
            String customer = [SELECT pse__Account__r.Name FROM pse__Proj__c WHERE Id = :project.Id].pse__Account__r.Name;
            EmburseProjectSyncController.MilestonePageDto page;

            System.runAs(admin()) {
                page = EmburseProjectSyncController.getMilestones(null, null, null, 25, 1);
            }

            Assert.areEqual(1, page.rows.size(), 'One row');
            Assert.areEqual(customer, page.rows[0].customerName, 'The customer is the account of the project');
            Assert.isTrue(page.rows[0].canSync, 'The Salesforce Id is the allocation key, so nothing blocks the row');
            Assert.isNull(page.rows[0].blockReason, 'No block reason');
        }
    }

    @IsTest
    static void shouldFilterBySyncStatusAndSearch_WhenFiltersAreGiven() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(5);
            milestones[0].Emburse_Allocation_Sync_Status__c = 'Failed';
            milestones[1].Emburse_Allocation_Sync_Status__c = 'Skipped';
            milestones[2].Emburse_Allocation_Sync_Status__c = 'Held';
            milestones[3].Emburse_Allocation_Sync_Status__c = 'Synced';
            milestones[4].Emburse_Allocation_Sync_Status__c = 'Synced';
            milestones[4].Emburse_Allocation_Sync_Message__c = 'APPROVER_OMITTED';
            update milestones;
            EmburseProjectSyncController.MilestonePageDto failed;
            EmburseProjectSyncController.MilestonePageDto skipped;
            EmburseProjectSyncController.MilestonePageDto gap;
            EmburseProjectSyncController.MilestonePageDto everything;
            EmburseProjectSyncController.MilestonePageDto oldSyncedFilter;
            EmburseProjectSyncController.MilestonePageDto held;
            EmburseProjectSyncController.MilestonePageDto byName;
            EmburseProjectSyncController.MilestonePageDto byStatus;
            EmburseProjectSyncController.MilestonePageDto byCustomer;

            System.runAs(admin()) {
                failed = EmburseProjectSyncController.getMilestones(null, null, 'FAILED', 25, 1);
                skipped = EmburseProjectSyncController.getMilestones(null, null, 'SKIPPED', 25, 1);
                gap = EmburseProjectSyncController.getMilestones(null, null, 'GAP', 25, 1);
                everything = EmburseProjectSyncController.getMilestones(null, null, 'ALL', 25, 1);
                oldSyncedFilter = EmburseProjectSyncController.getMilestones(null, null, 'SYNCED', 25, 1);
                held = EmburseProjectSyncController.getMilestones(null, null, 'HELD', 25, 1);
                byName = EmburseProjectSyncController.getMilestones('EPS 2 Revenue', null, null, 25, 1);
                byStatus = EmburseProjectSyncController.getMilestones(null, 'No Such Status', null, 25, 1);
                byCustomer = EmburseProjectSyncController.getMilestones('EPS Test Account', null, null, 25, 1);
            }

            Assert.areEqual(milestones[0].Id, failed.rows[0].milestoneId, 'Failed filter');
            Assert.areEqual(milestones[1].Id, skipped.rows[0].milestoneId, 'Skipped filter');
            Assert.areEqual(milestones[4].Id, gap.rows[0].milestoneId, 'Sent with a data gap filter');
            Assert.areEqual(4, everything.total, 'The list holds failed, held, skipped and data-gap milestones, never a clean synced one');
            Assert.areEqual(4, oldSyncedFilter.total, 'A filter value that is not a known one never lists clean synced milestones');
            Assert.areEqual(milestones[2].Id, held.rows[0].milestoneId, 'Held filter');
            Assert.areEqual(1, byName.total, 'Search by name');
            Assert.areEqual(0, byStatus.total, 'Milestone status filter');
            Assert.areEqual(4, byCustomer.total, 'Search by customer (account) name');
        }
    }

    // ---------------------------------------------------------------- starting a sync

    @IsTest
    static void shouldQueueDryRun_WhenSettingIsDryRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-9"}'));
            EmburseProjectSyncController.RunDto dto;

            System.runAs(operator()) {
                Test.startTest();
                dto = EmburseProjectSyncController.startSyncForMilestones(idsOf(milestones));
                Test.stopTest();
            }

            Assert.isTrue(dto.dryRun, 'The backend setting decides');
            Assert.areEqual('QUEUED', dto.status, 'Queued run returned');
            Assert.areEqual('MANUAL', dto.triggerType, 'Manual trigger');
            Assert.areEqual(0, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Queued'], 'A dry run does not mark milestones');
        }
    }

    @IsTest
    static void shouldQueueRealSync_WhenSettingIsNotDryRunAndOperatorStarts() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(false);
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-10"}'));
            EmburseProjectSyncController.RunDto dto;

            System.runAs(operator()) {
                Test.startTest();
                dto = EmburseProjectSyncController.startSyncForMilestones(idsOf(milestones));
                Test.stopTest();
            }

            Assert.isFalse(dto.dryRun, 'Real run');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :dto.recordId], 'Pending items');
            Assert.areEqual(2, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Queued'], 'Milestones queued');
            Assert.areEqual(
                2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :dto.recordId AND Allocation_Key__c = :String.valueOf(milestones[0].Id)]
                + [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :dto.recordId AND Allocation_Key__c = :String.valueOf(milestones[1].Id)],
                'The allocation key of each item is the Milestone Id'
            );
        }
    }

    @IsTest
    static void shouldStartDefaultRun_WhenQuickActionSyncsOneMilestone() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-11"}'));
            EmburseProjectSyncController.RunDto dto;

            System.runAs(operator()) {
                Test.startTest();
                dto = EmburseProjectSyncController.startSyncForMilestone(String.valueOf(milestones[0].Id));
                Test.stopTest();
            }

            Assert.isTrue(dto.dryRun, 'The quick action follows the backend dry-run setting');
            Assert.areEqual('BY_ID', dto.mode, 'One milestone is a BY_ID run');
        }
    }

    @IsTest
    static void shouldRefuse_WhenNoOrInvalidMilestonesAreSelected() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();

            String none = messageOfFailedStart(admin(), new List<String>());
            String notAMilestone = messageOfFailedStart(admin(), new List<String>{ String.valueOf(project.Id) });

            Assert.isTrue(none.contains('at least one'), 'Empty selection, got: ' + none);
            Assert.isTrue(notAMilestone.contains('not a milestone id'), 'Wrong object, got: ' + notAMilestone);
        }
    }

    @IsTest
    static void shouldRefuse_WhenARunIsAlreadyActive() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);

            String message = messageOfFailedStart(admin(), idsOf(milestones));

            Assert.isTrue(message.contains('already in progress'), 'Message, got: ' + message);
        }
    }

    // ---------------------------------------------------------------- retries

    private static Emburse_Project_Sync_Run__c givenRunWithRetryableItem(Boolean dryRun) {
        List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
        Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('COMPLETED_WITH_ERRORS', 'SCHEDULED', 'ALL', dryRun);
        EmburseProjectSyncTestDataFactory.insertItem(run.Id, milestones[0], 'FAILED', 'HTTP_503', true);
        EmburseProjectSyncTestDataFactory.insertItem(run.Id, milestones[1], 'HELD', 'KEY_MISSING', true);
        return run;
    }

    @IsTest
    static void shouldStartRetryRun_WhenRunHasRetryableItems() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            Emburse_Project_Sync_Run__c original = givenRunWithRetryableItem(false);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-12"}'));
            EmburseProjectSyncController.RunDto dto;

            System.runAs(admin()) {
                Test.startTest();
                dto = EmburseProjectSyncController.retryRun(String.valueOf(original.Id));
                Test.stopTest();
            }

            Assert.areEqual('RETRY', dto.triggerType, 'Retry trigger');
            Assert.areEqual(original.Id, dto.retryOfRunId, 'Linked to the original run');
            Assert.areEqual(1, dto.retryAttempt, 'Attempt number');
            Assert.isFalse(dto.dryRun, 'Same dry-run setting as the original');
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :dto.recordId], 'Only the retryable milestone is retried');
        }
    }

    @IsTest
    static void shouldRefuseRetry_WhenNothingCanBeRetried() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('COMPLETED', 'MANUAL', 'ALL', false);
            String message;

            System.runAs(admin()) {
                try {
                    EmburseProjectSyncController.retryRun(String.valueOf(run.Id));
                    Assert.fail('Expected AuraHandledException');
                } catch (AuraHandledException e) {
                    message = e.getMessage();
                }
            }

            Assert.isTrue(message.contains('Nothing in this run can be retried'), 'Message, got: ' + message);
        }
    }

    @IsTest
    static void shouldRefuseRetry_WhenRunIdIsNotARun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            String message;

            System.runAs(admin()) {
                try {
                    EmburseProjectSyncController.retryRun(String.valueOf(project.Id));
                    Assert.fail('Expected AuraHandledException');
                } catch (AuraHandledException e) {
                    message = e.getMessage();
                }
            }

            Assert.areEqual('Run not found or not accessible.', message, 'Sanitised message');
        }
    }

    @IsTest
    static void shouldRetryChosenMilestones_WhenTheirLatestResultIsRetryable() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            Emburse_Project_Sync_Run__c original = givenRunWithRetryableItem(false);
            List<pse__Milestone__c> milestones = [SELECT Id FROM pse__Milestone__c ORDER BY Name ASC];
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-13"}'));
            EmburseProjectSyncController.RunDto dto;

            System.runAs(admin()) {
                Test.startTest();
                dto = EmburseProjectSyncController.retryMilestones(idsOf(milestones));
                Test.stopTest();
            }

            Assert.areEqual('RETRY', dto.triggerType, 'Retry trigger');
            Assert.areEqual(original.Id, dto.retryOfRunId, 'Linked to the run of the retried item');
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :dto.recordId], 'The held milestone needs a data fix, not a retry');
        }
    }

    @IsTest
    static void shouldRefuseRetryMilestones_WhenNoneIsRetryable() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            givenSettings(true);
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            String message;

            System.runAs(admin()) {
                try {
                    EmburseProjectSyncController.retryMilestones(idsOf(milestones));
                    Assert.fail('Expected AuraHandledException');
                } catch (AuraHandledException e) {
                    message = e.getMessage();
                }
            }

            Assert.isTrue(message.contains('None of the selected milestones'), 'Message, got: ' + message);
        }
    }

    // ---------------------------------------------------------------- run and item reads

    @IsTest
    static void shouldReturnNewestRun_WhenRecordIdIsBlank() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c older = EmburseProjectSyncTestDataFactory.insertRun('COMPLETED', 'MANUAL', 'ALL', true);
            Test.setCreatedDate(older.Id, System.now().addDays(-1));
            Emburse_Project_Sync_Run__c newest = EmburseProjectSyncTestDataFactory.insertRun('FAILED', 'SCHEDULED', 'ALL', false);
            EmburseProjectSyncController.RunDto dto;

            System.runAs(admin()) {
                dto = EmburseProjectSyncController.getRun(null);
            }

            Assert.areEqual(newest.Id, dto.recordId, 'Newest run');
            Assert.isTrue(dto.isTerminal, 'FAILED is final');
        }
    }

    @IsTest
    static void shouldReturnRetryableCount_WhenReadingHistory() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenRunWithRetryableItem(false);
            List<EmburseProjectSyncController.RunDto> history;

            System.runAs(admin()) {
                history = EmburseProjectSyncController.getHistory(5);
            }

            Assert.areEqual(1, history.size(), 'One run');
            Assert.areEqual(run.Id, history[0].recordId, 'Run id');
            Assert.areEqual(1, history[0].retryableCount, 'One item can be retried');
        }
    }

    @IsTest
    static void shouldFilterItems_WhenOutcomeFilterIsGiven() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenRunWithRetryableItem(false);
            String runId = String.valueOf(run.Id);
            List<EmburseProjectSyncController.ItemDto> all;
            List<EmburseProjectSyncController.ItemDto> exceptions;
            List<EmburseProjectSyncController.ItemDto> retryable;
            List<EmburseProjectSyncController.ItemDto> held;

            System.runAs(admin()) {
                all = EmburseProjectSyncController.getRunItems(runId, 'ALL');
                exceptions = EmburseProjectSyncController.getRunItems(runId, 'EXCEPTIONS');
                retryable = EmburseProjectSyncController.getRunItems(runId, 'RETRYABLE');
                held = EmburseProjectSyncController.getRunItems(runId, 'HELD');
            }

            Assert.areEqual(2, all.size(), 'All items');
            Assert.areEqual(2, exceptions.size(), 'Held and failed');
            Assert.areEqual(1, retryable.size(), 'Retryable');
            Assert.areEqual('FAILED', retryable[0].outcome, 'The failed item is the retryable one');
            Assert.areEqual('HTTP_503', retryable[0].reason, 'Reason');
            Assert.areEqual(1, held.size(), 'One outcome value');
            Assert.areEqual('DATA_FIX', held[0].retryClass, 'Held needs a data fix');
        }
    }

    @IsTest
    static void shouldRefuseItems_WhenFilterOrRunIdIsInvalid() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenRunWithRetryableItem(false);
            String filterMessage;
            String idMessage;

            System.runAs(admin()) {
                try {
                    EmburseProjectSyncController.getRunItems(String.valueOf(run.Id), 'BOGUS');
                } catch (AuraHandledException e) {
                    filterMessage = e.getMessage();
                }
                try {
                    EmburseProjectSyncController.getRunItems(null, 'ALL');
                } catch (AuraHandledException e) {
                    idMessage = e.getMessage();
                }
            }

            Assert.areEqual('Unknown result filter.', filterMessage, 'Unknown filter');
            Assert.areEqual('Run not found or not accessible.', idMessage, 'Blank run id');
        }
    }
}
