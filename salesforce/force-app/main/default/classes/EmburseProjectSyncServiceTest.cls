/**
 * Tests of EmburseProjectSyncService (CRTN-265/246): validation, request and report mapping, retry classification,
 * applying results to Items and milestones (bulk, idempotent, no-op skip, Is_Latest__c), starting a run, releasing a
 * run without results, automatic retry and the failure email.
 */
@IsTest
private with sharing class EmburseProjectSyncServiceTest {

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.grantRunnerAccess();
    }

    private class Fixture {
        List<pse__Milestone__c> milestones;
        Emburse_Project_Sync_Run__c run;
    }

    private static Fixture givenBulkRun(Integer count, String mode, Boolean dryRun, Boolean withPendingItems) {
        Fixture fixture = new Fixture();
        fixture.milestones = EmburseProjectSyncTestDataFactory.insertMilestones(count);
        fixture.run = withPendingItems
            ? EmburseProjectSyncTestDataFactory.insertRunWithPendingItems(
                fixture.milestones, EmburseProjectSyncService.STATUS_COMPLETED, EmburseProjectSyncService.TRIGGER_MANUAL, dryRun)
            : EmburseProjectSyncTestDataFactory.insertRun(
                EmburseProjectSyncService.STATUS_COMPLETED, EmburseProjectSyncService.TRIGGER_SCHEDULED, mode, dryRun);
        return fixture;
    }

    private static Integer countItems(Id runRecordId, String outcome) {
        return [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runRecordId AND Outcome__c = :outcome];
    }

    // ---------------------------------------------------------------- endpoints, settings, ids

    @IsTest
    static void shouldBuildEndpointsFromTheNamedCredential_WhenSettingsAreOverridden() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.Settings settings = EmburseProjectSyncTestDataFactory.buildSettings(true, null, null);
            settings.mulePath = 'custom/path/';
            EmburseProjectSyncService.settingsOverride = settings;

            Assert.areEqual('callout:Mule_Integration_API/custom/path', EmburseProjectSyncService.runsEndpoint(), 'Path is normalised');
            Assert.areEqual(
                'callout:Mule_Integration_API/custom/path/a%2Fb', EmburseProjectSyncService.runEndpoint('a/b'),
                'Run id is url-encoded'
            );
        }
    }

    @IsTest
    static void shouldClampMaximum_WhenOutOfRange() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.areEqual(200, EmburseProjectSyncService.clampMaxMilestones(null), 'Blank uses the Mule limit');
            Assert.areEqual(200, EmburseProjectSyncService.clampMaxMilestones(0), 'Zero uses the Mule limit');
            Assert.areEqual(200, EmburseProjectSyncService.clampMaxMilestones(500), 'Above the limit is clamped');
            Assert.areEqual(50, EmburseProjectSyncService.clampMaxMilestones(50), 'Valid value kept');
        }
    }

    @IsTest
    static void shouldReturnDistinctIds_WhenInputHasDuplicatesAndBlanks() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            String first = String.valueOf(milestones[0].Id);
            String second = String.valueOf(milestones[1].Id);

            List<Id> ids = EmburseProjectSyncService.parseMilestoneIds(new List<String>{ first, ' ', second, first }, 200);

            Assert.areEqual(new List<Id>{ milestones[0].Id, milestones[1].Id }, ids, 'Order kept, duplicates and blanks removed');
        }
    }

    @IsTest
    static void shouldAcceptFifteenCharacterId_WhenParsingMilestoneId() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            String shortId = String.valueOf(milestones[0].Id).left(15);

            Assert.areEqual(milestones[0].Id, EmburseProjectSyncService.parseMilestoneId(shortId), '15 characters give the 18 character id');
        }
    }

    @IsTest
    static void shouldThrow_WhenNoMilestoneIdsAreGiven() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            try {
                EmburseProjectSyncService.parseMilestoneIds(new List<String>(), 200);
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('at least one'), 'Message asks for a selection');
            }
        }
    }

    @IsTest
    static void shouldThrow_WhenIdBelongsToAnotherObject() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Proj__c project = EmburseProjectSyncTestDataFactory.insertProject();
            try {
                EmburseProjectSyncService.parseMilestoneIds(new List<String>{ String.valueOf(project.Id) }, 200);
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('not a milestone id'), 'Message names the problem');
            }
        }
    }

    @IsTest
    static void shouldThrow_WhenMoreThanTheMaximumAreGiven() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(3);
            List<String> ids = new List<String>();
            for (pse__Milestone__c milestone : milestones) {
                ids.add(String.valueOf(milestone.Id));
            }
            try {
                EmburseProjectSyncService.parseMilestoneIds(ids, 2);
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('at most 2'), 'Message names the limit');
            }
        }
    }

    // ---------------------------------------------------------------- request and report mapping

    @IsTest
    static void shouldMapMuleTrigger_WhenTriggerIsScheduledOrManual() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.areEqual('SCHEDULED', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_SCHEDULED), 'Daily job');
            Assert.areEqual('SCHEDULED', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_AUTO_RETRY), 'Auto retry');
            Assert.areEqual('MANUAL', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_MANUAL), 'Operator');
            Assert.areEqual('MANUAL', EmburseProjectSyncService.muleTrigger(EmburseProjectSyncService.TRIGGER_RETRY), 'Manual retry');
        }
    }

    @IsTest
    static void shouldIncludeMilestoneIds_WhenModeIsById() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.buildRun('QUEUED', 'MANUAL', 'BY_ID', true);

            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(
                EmburseProjectSyncService.buildRequestJson(run, new List<String>{ '001', '002' })
            );

            Assert.areEqual(new Set<String>{ 'dryRun', 'mode', 'trigger', 'requestedBy', 'milestoneIds' }, body.keySet(), 'Only contract fields');
            Assert.areEqual(true, body.get('dryRun'), 'Dry run flag');
            Assert.areEqual(2, ((List<Object>) body.get('milestoneIds')).size(), 'Ids sent');
        }
    }

    @IsTest
    static void shouldOmitMilestoneIds_WhenModeIsAll() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.buildRun('QUEUED', 'SCHEDULED', 'ALL', false);

            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(
                EmburseProjectSyncService.buildRequestJson(run, new List<String>{ '001' })
            );

            Assert.isFalse(body.containsKey('milestoneIds'), 'ALL sends no ids');
            Assert.areEqual('SCHEDULED', body.get('trigger'), 'Trigger mapped');
        }
    }

    @IsTest
    static void shouldCopyStatusCountsAndReasons_WhenApplyingReport() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'BY_ID', false);
            run.Error_Text__c = 'old error';
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            List<Map<String, Object>> entries = new List<Map<String, Object>>{
                EmburseProjectSyncTestDataFactory.outcomeEntry(milestones[0].Id, 'SENT', null),
                EmburseProjectSyncTestDataFactory.outcomeEntry(milestones[1].Id, 'FAILED', 'HTTP_500')
            };

            EmburseProjectSyncService.applyRunReport(run, EmburseProjectSyncService.parseReport(
                EmburseProjectSyncTestDataFactory.reportJson('COMPLETED_WITH_ERRORS', entries, true)
            ));

            Assert.areEqual('COMPLETED_WITH_ERRORS', run.Status__c, 'Mule status copied');
            Assert.areEqual(2, run.Received__c, 'Received count');
            Assert.areEqual(1, run.Sent_Count__c, 'Sent count');
            Assert.areEqual(1, run.Failed_Count__c, 'Failed count');
            Assert.isNull(run.Error_Text__c, 'The Mule report replaces the error text');
            Assert.isTrue(run.Reasons_Json__c.contains('KEY_MISSING'), 'Reasons stored');
            Assert.isNotNull(run.Finished_At__c, 'Finish time set for a final status');
            Assert.isTrue(run.Write_Active__c, 'Write flag copied');
        }
    }

    @IsTest
    static void shouldStoreErrorCodeAndMessage_WhenReportHasError() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);
            Map<String, Object> report = new Map<String, Object>{
                'status' => 'FAILED', 'error' => new Map<String, Object>{ 'code' => 'EMBURSE_AUTH', 'message' => 'denied' }
            };

            EmburseProjectSyncService.applyRunReport(run, report);

            Assert.areEqual('FAILED', run.Status__c, 'Status');
            Assert.areEqual('EMBURSE_AUTH: denied', run.Error_Text__c, 'Code and message');
        }
    }

    @IsTest
    static void shouldThrow_WhenReportIsNotJson() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            try {
                EmburseProjectSyncService.parseReport('<html>');
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('could not be read'), 'Message for an unreadable body');
            }
        }
    }

    @IsTest
    static void shouldIgnoreEntriesWithoutValidMilestoneId_WhenParsingOutcomes() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            Map<String, Object> report = new Map<String, Object>{
                'outcomes' => new List<Object>{
                    EmburseProjectSyncTestDataFactory.outcomeEntry(milestones[0].Id, 'SENT', null),
                    new Map<String, Object>{ 'recordId' => 'not-an-id', 'outcome' => 'SENT' },
                    new Map<String, Object>{ 'recordId' => String.valueOf(milestones[0].Id) },
                    'text'
                }
            };

            List<EmburseProjectSyncService.Outcome> outcomes = EmburseProjectSyncService.parseOutcomes(report);

            Assert.areEqual(1, outcomes.size(), 'Only the valid entry is kept');
            Assert.areEqual(milestones[0].Id, outcomes[0].milestoneId, 'Milestone id parsed');
        }
    }

    // ---------------------------------------------------------------- retry classification

    @IsTest
    static void shouldClassifyHeldAsDataFix_WhenReasonIsUnknownOrDataRelated() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.areEqual('DATA_FIX', EmburseProjectSyncService.classify('HELD', 'KEY_MISSING'), 'Known data reason');
            Assert.areEqual('DATA_FIX', EmburseProjectSyncService.classify('HELD', 'SOMETHING_ELSE'), 'Held always needs a data fix');
        }
    }

    @IsTest
    static void shouldClassifyFailedAsRetryable_WhenReasonIsTransient() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.areEqual('RETRYABLE', EmburseProjectSyncService.classify('FAILED', 'HTTP_503'), 'Transient failure');
            Assert.areEqual('RETRYABLE', EmburseProjectSyncService.classify('FAILED', null), 'No reason');
        }
    }

    @IsTest
    static void shouldClassifyFailedByReason_WhenReasonNeedsAFixOrADecision() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.areEqual('DATA_FIX', EmburseProjectSyncService.classify('FAILED', 'PERSON_NOT_IN_EMBURSE'), 'Data fix');
            Assert.areEqual('BLOCKED', EmburseProjectSyncService.classify('FAILED', 'REOPEN_NOT_CONFIRMED'), 'Needs a decision');
            Assert.areEqual('BLOCKED', EmburseProjectSyncService.classify('SKIPPED', 'WRITE_DISABLED'), 'Writes disabled');
        }
    }

    @IsTest
    static void shouldClassifyAsNone_WhenOutcomeNeedsNoAction() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            for (String outcome : new List<String>{ 'SENT', 'CLOSED', 'WOULD_SEND', 'WOULD_CLOSE', 'UNCHANGED' }) {
                Assert.areEqual('NONE', EmburseProjectSyncService.classify(outcome, 'X'), outcome + ' needs nothing');
            }
            Assert.areEqual('NONE', EmburseProjectSyncService.classify('SKIPPED', 'OTHER'), 'Skipped without a known reason');
        }
    }

    // ---------------------------------------------------------------- milestone status rules (in memory)

    @IsTest
    static void shouldSetSynced_WhenOutcomeIsSent() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Milestone__c milestone = new pse__Milestone__c(Emburse_Allocation_Sync_Status__c = 'Queued');
            Datetime now = System.now();

            Boolean changed = EmburseProjectSyncService.applyToMilestone(milestone, 'SENT', null, null, now);

            Assert.isTrue(changed, 'Status changed');
            Assert.areEqual('Synced', milestone.Emburse_Allocation_Sync_Status__c, 'Real write gives Synced');
            Assert.areEqual(now, milestone.Emburse_Allocation_Last_Synced__c, 'Time stamp set');
        }
    }

    @IsTest
    static void shouldKeepTheNotice_WhenSentWithMissingData() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Milestone__c milestone = new pse__Milestone__c(Emburse_Allocation_Sync_Status__c = 'Queued');

            EmburseProjectSyncService.applyToMilestone(milestone, 'SENT', 'RESOURCE_ID_MISSING', null, System.now());

            Assert.areEqual('Synced', milestone.Emburse_Allocation_Sync_Status__c, 'The allocation was sent, so it is Synced');
            Assert.areEqual('RESOURCE_ID_MISSING', milestone.Emburse_Allocation_Sync_Message__c, 'The data gap is kept as the message');

            EmburseProjectSyncService.applyToMilestone(milestone, 'SENT', null, null, System.now());

            Assert.isNull(milestone.Emburse_Allocation_Sync_Message__c, 'A later complete send clears the notice');
        }
    }

    @IsTest
    static void shouldNeverSetSynced_WhenOutcomeIsDryRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Milestone__c milestone = new pse__Milestone__c(Emburse_Allocation_Sync_Status__c = 'Not Synced');

            EmburseProjectSyncService.applyToMilestone(milestone, 'WOULD_SEND', null, null, System.now());

            Assert.areEqual('Not Synced', milestone.Emburse_Allocation_Sync_Status__c, 'A dry run is not a sync');
            Assert.areEqual('Ready to send', milestone.Emburse_Allocation_Sync_Message__c, 'Message says ready to send');
            Assert.isNull(milestone.Emburse_Allocation_Last_Synced__c, 'No time stamp');
        }
    }

    @IsTest
    static void shouldKeepSynced_WhenDryRunFollowsARealSync() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Milestone__c milestone = new pse__Milestone__c(
                Emburse_Allocation_Sync_Status__c = 'Synced', Emburse_Allocation_Last_Synced__c = System.now().addDays(-1)
            );

            EmburseProjectSyncService.applyToMilestone(milestone, 'WOULD_CLOSE', 'WRITE_DISABLED', null, System.now());

            Assert.areEqual('Synced', milestone.Emburse_Allocation_Sync_Status__c, 'Good state is kept');
            Assert.areEqual('Ready to close', milestone.Emburse_Allocation_Sync_Message__c, 'Message says ready to close when writes are disabled');
        }
    }

    @IsTest
    static void shouldSkipWrite_WhenResultDoesNotChangeTheMilestone() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Milestone__c milestone = new pse__Milestone__c(Emburse_Allocation_Sync_Status__c = 'Not Synced');
            Assert.isTrue(EmburseProjectSyncService.applyToMilestone(milestone, 'WOULD_SEND', null, null, System.now()), 'First result changes the message');

            Boolean changedAgain = EmburseProjectSyncService.applyToMilestone(milestone, 'WOULD_SEND', null, null, System.now());

            Assert.isFalse(changedAgain, 'The same result again is a no-op: no DML');
        }
    }

    @IsTest
    static void shouldKeepSyncedMilestoneUntouched_WhenOutcomeIsUnchanged() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            pse__Milestone__c milestone = new pse__Milestone__c(
                Emburse_Allocation_Sync_Status__c = 'Closed in Emburse', Emburse_Allocation_Last_Synced__c = System.now().addDays(-2)
            );

            Boolean changed = EmburseProjectSyncService.applyToMilestone(milestone, 'UNCHANGED', null, null, System.now());

            Assert.isFalse(changed, 'UNCHANGED on a synced milestone changes nothing');
        }
    }

    // ---------------------------------------------------------------- applying results to records

    @IsTest
    static void shouldSyncAllMilestonesAndItems_WhenBulkRunSucceeds() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(251, EmburseProjectSyncService.MODE_BY_ID, false, true);
            Id runId = fixture.run.Id;

            Test.startTest();
            EmburseProjectSyncService.applyOutcomes(
                fixture.run, EmburseProjectSyncTestDataFactory.outcomesFor(fixture.milestones, 'SENT', null), true
            );
            Test.stopTest();

            Assert.areEqual(251, countItems(runId, 'SENT'), 'Every item has its outcome');
            Assert.areEqual(251, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Is_Latest__c = true], 'Every item is the latest');
            Assert.areEqual(
                251, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Synced' AND Emburse_Allocation_Last_Run__c = :runId],
                'Every milestone is Synced and points to the run'
            );
        }
    }

    @IsTest
    static void shouldMoveIsLatest_WhenALaterRunReportsTheSameMilestone() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture first = givenBulkRun(3, EmburseProjectSyncService.MODE_BY_ID, false, true);
            EmburseProjectSyncService.applyOutcomes(first.run, EmburseProjectSyncTestDataFactory.outcomesFor(first.milestones, 'SENT', null), true);
            Emburse_Project_Sync_Run__c second = EmburseProjectSyncTestDataFactory.insertRunWithPendingItems(
                first.milestones, 'COMPLETED_WITH_ERRORS', 'MANUAL', false
            );
            Id firstId = first.run.Id;
            Id secondId = second.Id;

            Test.startTest();
            EmburseProjectSyncService.applyOutcomes(second, EmburseProjectSyncTestDataFactory.outcomesFor(first.milestones, 'FAILED', 'HTTP_500'), true);
            Test.stopTest();

            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :firstId AND Is_Latest__c = true], 'Older items are no longer latest');
            Assert.areEqual(3, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :secondId AND Is_Latest__c = true AND Retry_Class__c = 'RETRYABLE'], 'Newest items are latest and retryable');
            Assert.areEqual(3, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Failed'], 'Milestones show the newest result');
        }
    }

    @IsTest
    static void shouldNotDuplicateItems_WhenSameResultsAreAppliedTwice() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(3, EmburseProjectSyncService.MODE_ALL, false, false);
            List<EmburseProjectSyncService.Outcome> outcomes = EmburseProjectSyncTestDataFactory.outcomesFor(fixture.milestones, 'SENT', null);
            Id runId = fixture.run.Id;

            EmburseProjectSyncService.applyOutcomes(fixture.run, outcomes, true);
            EmburseProjectSyncService.applyOutcomes(fixture.run, outcomes, true);

            Assert.areEqual(3, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId], 'One item per milestone, no duplicates');
        }
    }

    @IsTest
    static void shouldCreateNoItem_WhenAllRunReportsUnchanged() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(2, EmburseProjectSyncService.MODE_ALL, false, false);
            Id runId = fixture.run.Id;

            EmburseProjectSyncService.applyOutcomes(
                fixture.run, EmburseProjectSyncTestDataFactory.outcomesFor(fixture.milestones, 'UNCHANGED', null), true
            );

            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId], 'UNCHANGED of an ALL run is not stored');
            Assert.areEqual(2, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Synced'], 'Milestones that were never marked become Synced');
        }
    }

    @IsTest
    static void shouldStoreFailedOutcome_WhenOutcomeValueIsUnknown() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(1, EmburseProjectSyncService.MODE_BY_ID, false, true);
            Id runId = fixture.run.Id;

            EmburseProjectSyncService.applyOutcomes(
                fixture.run, EmburseProjectSyncTestDataFactory.outcomesFor(fixture.milestones, 'BOGUS', 'x'), true
            );

            Emburse_Project_Sync_Item__c item = [SELECT Outcome__c, Reason__c, Retry_Class__c FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId];
            Assert.areEqual('FAILED', item.Outcome__c, 'Unknown outcome is a failure');
            Assert.isTrue(item.Reason__c.startsWith('UNKNOWN_OUTCOME BOGUS'), 'Reason names the value');
        }
    }

    @IsTest
    static void shouldFallBackToExceptions_WhenReportHasNoOutcomesList() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(3, EmburseProjectSyncService.MODE_BY_ID, false, true);
            List<Map<String, Object>> entries = new List<Map<String, Object>>{
                EmburseProjectSyncTestDataFactory.outcomeEntry(fixture.milestones[0].Id, 'HELD', 'KEY_MISSING')
            };
            Map<String, Object> report = EmburseProjectSyncService.parseReport(
                EmburseProjectSyncTestDataFactory.reportJson('COMPLETED_WITH_ERRORS', entries, false)
            );
            Id runId = fixture.run.Id;

            Assert.isFalse(EmburseProjectSyncService.hasOutcomes(report), 'An older Mule build sends no outcomes list');
            EmburseProjectSyncService.applyOutcomes(fixture.run, EmburseProjectSyncService.parseOutcomes(report), false);

            Assert.areEqual(1, countItems(runId, 'HELD'), 'Held record from exceptions');
            Assert.areEqual(2, countItems(runId, 'SENT'), 'Pending items that are not listed are inferred as sent');
            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Reason__c = 'INFERRED_FROM_COUNTS'], 'Inference is marked');
            Assert.areEqual(1, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Held'], 'Held milestone');
        }
    }

    @IsTest
    static void shouldInferWouldSend_WhenDryRunReportHasNoOutcomesList() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(2, EmburseProjectSyncService.MODE_BY_ID, true, true);
            Id runId = fixture.run.Id;

            EmburseProjectSyncService.applyOutcomes(fixture.run, new List<EmburseProjectSyncService.Outcome>(), false);

            Assert.areEqual(2, countItems(runId, 'WOULD_SEND'), 'Dry run is inferred as would send');
            Assert.areEqual(0, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Synced'], 'A dry run never marks Synced');
        }
    }

    // ---------------------------------------------------------------- starting a run

    @IsTest
    static void shouldCreateRunItemsAndQueueMilestones_WhenRealSyncStarts() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(3);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-1"}'));

            Test.startTest();
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.startByMilestones(
                new List<Id>{ milestones[0].Id, milestones[1].Id, milestones[2].Id }, false, 'MANUAL', null, null, null
            );
            Test.stopTest();

            Emburse_Project_Sync_Run__c saved = EmburseProjectSyncService.getRunForJob(run.Id);
            Assert.areEqual('BY_ID', saved.Mode__c, 'Mode');
            Assert.areEqual('mule-1', saved.Run_Id__c, 'The queued callout stored the Mule run id');
            Assert.areEqual(3, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :run.Id], 'One pending item per milestone');
            Assert.areEqual(3, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Queued'], 'Milestones are marked Queued');
        }
    }

    @IsTest
    static void shouldNotQueueMilestones_WhenSyncIsADryRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-2"}'));

            Test.startTest();
            EmburseProjectSyncService.startByMilestones(new List<Id>{ milestones[0].Id, milestones[1].Id }, true, 'MANUAL', null, null, null);
            Test.stopTest();

            Assert.areEqual(0, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Queued'], 'A dry run changes no milestone');
        }
    }

    @IsTest
    static void shouldThrow_WhenARunIsAlreadyActive() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
            EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);

            try {
                EmburseProjectSyncService.startByMilestones(new List<Id>{ milestones[0].Id }, true, 'MANUAL', null, null, null);
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('already in progress'), 'Message names the active run');
            }
        }
    }

    @IsTest
    static void shouldThrow_WhenAMilestoneNoLongerExists() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(2);
            Id deletedId = milestones[1].Id;
            delete milestones[1];

            try {
                EmburseProjectSyncService.startByMilestones(new List<Id>{ milestones[0].Id, deletedId }, true, 'MANUAL', null, null, null);
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('not found'), 'Message says a milestone is missing');
            }
        }
    }

    @IsTest
    static void shouldIgnoreStaleRun_WhenFindingTheActiveRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c stale = EmburseProjectSyncTestDataFactory.insertRun('QUEUED', 'MANUAL', 'ALL', false);
            Test.setCreatedDate(stale.Id, System.now().addHours(-(EmburseProjectSyncService.ACTIVE_RUN_STALE_HOURS + 1)));
            Assert.isNull(EmburseProjectSyncService.findActiveRunId(), 'A stuck run does not block');

            Emburse_Project_Sync_Run__c fresh = EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);

            Assert.areEqual(fresh.Id, EmburseProjectSyncService.findActiveRunId(), 'A recent running run blocks');
        }
    }

    // ---------------------------------------------------------------- run without results

    @IsTest
    static void shouldFailItemsAndRevertMilestones_WhenRunEndsInFailed() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(2, EmburseProjectSyncService.MODE_BY_ID, false, true);
            for (pse__Milestone__c milestone : fixture.milestones) {
                milestone.Emburse_Allocation_Sync_Status__c = 'Queued';
            }
            update fixture.milestones;
            fixture.run.Status__c = EmburseProjectSyncService.STATUS_FAILED;
            Id runId = fixture.run.Id;

            EmburseProjectSyncService.releaseQueued(fixture.run);

            Assert.areEqual(2, [SELECT COUNT() FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId AND Outcome__c = 'FAILED' AND Reason__c = 'RUN_FAILED' AND Retry_Class__c = 'RETRYABLE'], 'Items become retryable failures');
            Assert.areEqual(2, [SELECT COUNT() FROM pse__Milestone__c WHERE Emburse_Allocation_Sync_Status__c = 'Failed'], 'Milestones leave Queued');
        }
    }

    @IsTest
    static void shouldSetNotSynced_WhenRunEndsInConflict() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Fixture fixture = givenBulkRun(1, EmburseProjectSyncService.MODE_BY_ID, false, true);
            fixture.milestones[0].Emburse_Allocation_Sync_Status__c = 'Queued';
            update fixture.milestones;
            fixture.run.Status__c = EmburseProjectSyncService.STATUS_CONFLICT;

            EmburseProjectSyncService.releaseQueued(fixture.run);

            pse__Milestone__c milestone = EmburseProjectSyncTestDataFactory.reloadMilestones(new Set<Id>{ fixture.milestones[0].Id }).values()[0];
            Assert.areEqual('Not Synced', milestone.Emburse_Allocation_Sync_Status__c, 'A conflict is not a failure of the milestone');
            Assert.areEqual('Another sync was in progress', milestone.Emburse_Allocation_Sync_Message__c, 'Message');
        }
    }

    // ---------------------------------------------------------------- automatic retry

    private static Emburse_Project_Sync_Run__c givenFinishedScheduledRun(String reason, Boolean dryRun, Integer retryAttempt) {
        List<pse__Milestone__c> milestones = EmburseProjectSyncTestDataFactory.insertMilestones(1);
        Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun(
            'COMPLETED_WITH_ERRORS', EmburseProjectSyncService.TRIGGER_SCHEDULED, EmburseProjectSyncService.MODE_ALL, dryRun
        );
        run.Retry_Attempt__c = retryAttempt;
        update run;
        EmburseProjectSyncTestDataFactory.insertItem(run.Id, milestones[0], 'FAILED', reason, true);
        EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, null, null);
        return EmburseProjectSyncService.getRunForJob(run.Id);
    }

    private static Integer countAutoRetryRuns() {
        return [SELECT COUNT() FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'AUTO_RETRY'];
    }

    @IsTest
    static void shouldStartAutoRetryRun_WhenScheduledRunHasRetryableItems() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenFinishedScheduledRun('HTTP_503', false, 0);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-3"}'));

            Test.startTest();
            EmburseProjectSyncService.scheduleAutoRetryIfNeeded(run);
            Test.stopTest();

            Emburse_Project_Sync_Run__c retry = [SELECT Retry_Of__c, Retry_Attempt__c, Mode__c FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'AUTO_RETRY'];
            Assert.areEqual(run.Id, retry.Retry_Of__c, 'Linked to the original run');
            Assert.areEqual(1, retry.Retry_Attempt__c, 'First retry');
            Assert.areEqual('BY_ID', retry.Mode__c, 'Retries only the failed milestones');
        }
    }

    @IsTest
    static void shouldNotAutoRetry_WhenOnlyDataFixItemsExist() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenFinishedScheduledRun('KEY_MISSING', false, 0);

            EmburseProjectSyncService.scheduleAutoRetryIfNeeded(run);

            Assert.areEqual(0, countAutoRetryRuns(), 'A data fix is never retried automatically');
        }
    }

    @IsTest
    static void shouldNotAutoRetry_WhenRunWasADryRun() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenFinishedScheduledRun('HTTP_503', true, 0);

            EmburseProjectSyncService.scheduleAutoRetryIfNeeded(run);

            Assert.areEqual(0, countAutoRetryRuns(), 'A dry run has nothing to retry');
        }
    }

    @IsTest
    static void shouldNotAutoRetry_WhenRetryLimitIsReached() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenFinishedScheduledRun('HTTP_503', false, 2);

            EmburseProjectSyncService.scheduleAutoRetryIfNeeded(run);

            Assert.areEqual(0, countAutoRetryRuns(), 'Auto_Retry_Max__c (2) is reached');
        }
    }

    @IsTest
    static void shouldNotAutoRetry_WhenRunWasManual() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = givenFinishedScheduledRun('HTTP_503', false, 0);
            run.Trigger__c = EmburseProjectSyncService.TRIGGER_MANUAL;

            EmburseProjectSyncService.scheduleAutoRetryIfNeeded(run);

            Assert.areEqual(0, countAutoRetryRuns(), 'Only scheduled runs retry on their own');
        }
    }

    // ---------------------------------------------------------------- notification

    @IsTest
    static void shouldNotNotify_WhenRunCompletedOrNoRecipientIsConfigured() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c ok = EmburseProjectSyncTestDataFactory.insertRun('COMPLETED', 'MANUAL', 'ALL', false);
            Emburse_Project_Sync_Run__c failed = EmburseProjectSyncTestDataFactory.insertRun('FAILED', 'MANUAL', 'ALL', false);
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, null, 'ops@example.com');
            Assert.isFalse(EmburseProjectSyncService.notifyIfNeeded(ok), 'A clean run sends no mail');

            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, null, null);

            Assert.isFalse(EmburseProjectSyncService.notifyIfNeeded(failed), 'No recipient, no mail');
        }
    }

    @IsTest
    static void shouldListCountsOnly_WhenBuildingNotification() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncTestDataFactory.insertRun('FAILED', 'SCHEDULED', 'ALL', false);
            run.Error_Text__c = 'SECRET-PAYLOAD-TEXT';
            run.Failed_Count__c = 4;

            Messaging.SingleEmailMessage mail = EmburseProjectSyncService.buildNotification(run, 'ops@example.com');

            Assert.isTrue(mail.getSubject().contains('FAILED'), 'Subject has the status');
            Assert.isTrue(mail.getPlainTextBody().contains('Failed: 4'), 'Body has the counts');
            Assert.isFalse(mail.getPlainTextBody().contains('SECRET-PAYLOAD-TEXT'), 'Error text is not mailed');
        }
    }
}
