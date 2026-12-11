/**
 * Tests of EmburseDataGapService and EmburseDataGapPurgeBatch (CRTN-234/245, 2026-12-04). The register is written by system code, so the
 * tests run as the runner (the deploying user with the throwaway permission set from the factory) and as a user without the custom permission.
 */
@IsTest
private class EmburseDataGapServiceTest {

    @TestSetup
    static void setup() {
        EmburseImportTestDataFactory.createUsers(); // also grants the runner access (grantRunnerAccess)
    }

    // ---------------------------------------------------------------- helpers

    private static Map<String, Object> gapMap(String type, String key, String name, Integer lines, Decimal amount) {
        return new Map<String, Object>{
            'gapKey' => type + '|' + key, 'gapType' => type, 'key' => key, 'name' => name, 'refId' => '003000000000001AAA',
            'lines' => lines, 'amount' => amount, 'currency' => 'USD', 'mixedCurrency' => false,
            'reports' => new List<String>{ 'PR-1', 'PR-2' }, 'firstLineDate' => '2026-11-01'
        };
    }

    /** A report as Mule sends it: serialized and parsed again, so the values are the untyped ones Apex sees. */
    private static Map<String, Object> reportOf(List<Map<String, Object>> gaps, List<String> cleared) {
        return (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(new Map<String, Object>{
            'gaps' => gaps, 'gapsTotal' => gaps.size(), 'cleared' => cleared
        }));
    }

    private static EmburseDataGapService.GapReport gapReportOf(List<Map<String, Object>> gaps, List<String> cleared) {
        return EmburseDataGapService.parse(reportOf(gaps, cleared));
    }

    private static Emburse_Import_Run__c insertRun() {
        Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
        insert run;
        return run;
    }

    private static Emburse_Data_Gap__c gapByKey(String gapKey) {
        return [
            SELECT Id, Gap_Type__c, Owner_Team__c, Status__c, Resolution__c, Resolved_On__c, Entity_Key__c, Entity_Name__c, Reference_Id__c,
                   Affected_Lines__c, Affected_Amount__c, Affected_Currency__c, Mixed_Currency__c, Report_Numbers__c, First_Line_Date__c,
                   First_Seen__c, Last_Seen__c, Seen_In_Runs__c, Reopen_Count__c, Last_Run__c, Notes__c
            FROM Emburse_Data_Gap__c WHERE Gap_Key__c = :gapKey
        ];
    }

    // ---------------------------------------------------------------- reading the report

    @IsTest
    static void shouldReportNotPresent_WhenTheReportHasNoGaps() {
        Assert.isFalse(EmburseDataGapService.parse(new Map<String, Object>{ 'status' => 'COMPLETED' }).present, 'An older Mule build sends no gaps');
        Assert.isFalse(EmburseDataGapService.parse('not json').present, 'An unreadable body is not a gap report');
        Assert.isFalse(EmburseDataGapService.parse((String) null).present, 'A blank body is not a gap report');
    }

    @IsTest
    static void shouldParseGapsAndCountInvalidOnes_WhenTheReportHasThem() {
        // Given: one good gap, one unknown type, one without key
        Map<String, Object> unknownType = gapMap('SPLIT_INVALID', 'X', null, 1, 1);
        Map<String, Object> noKey = gapMap('RESOURCE_NOT_FOUND', 'Y', null, 1, 1);
        noKey.remove('gapKey');

        // When
        EmburseDataGapService.GapReport parsed = gapReportOf(
            new List<Map<String, Object>>{ gapMap('RESOURCE_NOT_FOUND', '101179', 'Jane Doe', 12, 1840.50), unknownType, noKey },
            new List<String>{ 'PROJECT_NOT_FOUND|P1' }
        );

        // Then
        Assert.isTrue(parsed.present, 'Gaps are present');
        Assert.areEqual(1, parsed.gaps.size(), 'Only the valid gap is kept');
        Assert.areEqual(2, parsed.invalid, 'The two invalid gaps are counted');
        Assert.areEqual(3, parsed.total, 'Total is the number Mule reported');
        Assert.areEqual('RESOURCE_NOT_FOUND|101179', parsed.gaps[0].gapKey, 'Gap key');
        Assert.areEqual(1840.50, parsed.gaps[0].amount, 'Amount');
        Assert.areEqual(Date.newInstance(2026, 11, 1), parsed.gaps[0].firstLineDate, 'First line date');
        Assert.isTrue(parsed.cleared.contains('PROJECT_NOT_FOUND|P1'), 'Cleared key kept');
    }

    // ---------------------------------------------------------------- snapshot on the run

    @IsTest
    static void shouldWriteSnapshotAndCount_WhenTheReportHasGaps() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
            Map<String, Object> report = reportOf(
                new List<Map<String, Object>>{ gapMap('RESOURCE_NOT_FOUND', '101179', 'Jane Doe', 12, 1840.50), gapMap('PROJECT_NOT_FOUND', 'P9', null, 3, 20) },
                new List<String>()
            );

            // When
            EmburseDataGapService.applySnapshot(run, report);

            // Then
            Assert.areEqual(2, run.Data_Gap_Count__c.intValue(), 'Count');
            Map<String, Object> snapshot = (Map<String, Object>) JSON.deserializeUntyped(run.Data_Gaps_Json__c);
            Assert.areEqual(false, snapshot.get('cut'), 'Nothing was cut');
            Assert.areEqual(2, snapshot.get('gapsStored'), 'Both gaps stored');
            Map<String, Object> byType = (Map<String, Object>) snapshot.get('gaps');
            Assert.areEqual(1, ((List<Object>) byType.get('RESOURCE_NOT_FOUND')).size(), 'Grouped by type');
            Assert.areEqual(1, ((List<Object>) byType.get('PROJECT_NOT_FOUND')).size(), 'Grouped by type');
        }
    }

    @IsTest
    static void shouldKeepTheOldSnapshot_WhenTheReportHasNoGaps() {
        Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');
        run.Data_Gaps_Json__c = '{"old":true}';
        run.Data_Gap_Count__c = 7;

        EmburseDataGapService.applySnapshot(run, new Map<String, Object>{ 'status' => 'COMPLETED' });

        Assert.areEqual('{"old":true}', run.Data_Gaps_Json__c, 'Snapshot kept');
        Assert.areEqual(7, run.Data_Gap_Count__c.intValue(), 'Count kept');
    }

    @IsTest
    static void shouldCutTheSnapshotToTheFieldSize_WhenTheGapsAreTooLong() {
        // Given: 700 gaps with 300 character names are about 250000 characters
        List<Map<String, Object>> gaps = new List<Map<String, Object>>();
        String longName = 'N'.repeat(300);
        for (Integer i = 0; i < 700; i++) {
            gaps.add(gapMap('RESOURCE_NOT_FOUND', String.valueOf(1000 + i), longName, 1, 1));
        }
        Emburse_Import_Run__c run = EmburseImportTestDataFactory.buildRun('COMPLETED', 'SCHEDULED');

        // When
        EmburseDataGapService.applySnapshot(run, reportOf(gaps, new List<String>()));

        // Then
        Assert.isTrue(run.Data_Gaps_Json__c.length() <= 131072, 'The snapshot fits the field');
        Map<String, Object> snapshot = (Map<String, Object>) JSON.deserializeUntyped(run.Data_Gaps_Json__c);
        Assert.areEqual(true, snapshot.get('cut'), 'The snapshot says it was cut');
        Assert.isTrue((Integer) snapshot.get('gapsStored') < 700, 'Some gaps were dropped');
        Assert.areEqual(700, run.Data_Gap_Count__c.intValue(), 'The count is still the full number');
    }

    // ---------------------------------------------------------------- register

    @IsTest
    static void shouldCreateOpenGapsWithDefaultOwnerTeam_WhenTheyAreNew() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c run = insertRun();
            EmburseDataGapService.GapReport gapReport = gapReportOf(new List<Map<String, Object>>{
                gapMap('RESOURCE_NOT_FOUND', '101179', 'Jane Doe', 12, 1840.50),
                gapMap('SALESFORCE_USER_NOT_FOUND', '101180', null, 2, 10),
                gapMap('PROJECT_NOT_FOUND', 'P9', null, 3, 20),
                gapMap('ASSIGNMENT_REQUIRED_NOT_FOUND', '101181:P1', null, 1, 5)
            }, new List<String>());

            // When
            Test.startTest();
            EmburseDataGapService.SyncResult result = EmburseDataGapService.sync(run.Id, gapReport, System.now());
            Test.stopTest();

            // Then
            Assert.isNull(result.errorText, 'No error');
            Assert.areEqual(4, result.created, 'Four gaps created');
            Emburse_Data_Gap__c resourceGap = gapByKey('RESOURCE_NOT_FOUND|101179');
            Assert.areEqual('Open', resourceGap.Status__c, 'New gaps are Open');
            Assert.areEqual('Resource Data', resourceGap.Owner_Team__c, 'Owner team label from the type');
            Assert.areEqual('101179', resourceGap.Entity_Key__c, 'Entity key');
            Assert.areEqual('Jane Doe', resourceGap.Entity_Name__c, 'Name');
            Assert.areEqual(12, resourceGap.Affected_Lines__c.intValue(), 'Lines');
            Assert.areEqual(1840.50, resourceGap.Affected_Amount__c, 'Amount');
            Assert.areEqual('USD', resourceGap.Affected_Currency__c, 'Currency');
            Assert.areEqual('PR-1\nPR-2', resourceGap.Report_Numbers__c, 'Reports, one per line');
            Assert.areEqual(1, resourceGap.Seen_In_Runs__c.intValue(), 'Seen once');
            Assert.areEqual(0, resourceGap.Reopen_Count__c.intValue(), 'Not reopened');
            Assert.areEqual(run.Id, resourceGap.Last_Run__c, 'Linked to the run');
            Assert.isNotNull(resourceGap.First_Seen__c, 'First seen set');
            Assert.areEqual('Salesforce User Admin', gapByKey('SALESFORCE_USER_NOT_FOUND|101180').Owner_Team__c, 'User gap team');
            Assert.areEqual('Project Data', gapByKey('PROJECT_NOT_FOUND|P9').Owner_Team__c, 'Project gap team');
            Assert.areEqual('Assignment Data', gapByKey('ASSIGNMENT_REQUIRED_NOT_FOUND|101181:P1').Owner_Team__c, 'Assignment gap team');
        }
    }

    @IsTest
    static void shouldUpdateTheSameRecordAndKeepPeopleFields_WhenTheGapIsSeenAgain() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: a gap that an admin took over (In progress, other team, note)
            Emburse_Import_Run__c firstRun = insertRun();
            Emburse_Import_Run__c secondRun = insertRun();
            EmburseDataGapService.sync(firstRun.Id, gapReportOf(new List<Map<String, Object>>{ gapMap('RESOURCE_NOT_FOUND', '101179', 'Jane Doe', 12, 100) }, new List<String>()), System.now().addDays(-1));
            Emburse_Data_Gap__c taken = gapByKey('RESOURCE_NOT_FOUND|101179');
            taken.Status__c = 'In progress';
            taken.Owner_Team__c = 'Project Data';
            taken.Notes__c = 'Asked the data team';
            update taken;

            // When: the next run sees it with different numbers
            Test.startTest();
            EmburseDataGapService.SyncResult result = EmburseDataGapService.sync(secondRun.Id, gapReportOf(new List<Map<String, Object>>{ gapMap('RESOURCE_NOT_FOUND', '101179', 'Jane Doe', 5, 50) }, new List<String>()), System.now());
            Test.stopTest();

            // Then
            Assert.areEqual(1, result.updated, 'Updated, not created');
            Assert.areEqual(0, result.created, 'No duplicate');
            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Data_Gap__c], 'Still one record');
            Emburse_Data_Gap__c gap = gapByKey('RESOURCE_NOT_FOUND|101179');
            Assert.areEqual(2, gap.Seen_In_Runs__c.intValue(), 'Seen in two runs');
            Assert.areEqual(5, gap.Affected_Lines__c.intValue(), 'Numbers are those of the last run');
            Assert.areEqual(secondRun.Id, gap.Last_Run__c, 'Linked to the last run');
            Assert.areEqual('In progress', gap.Status__c, 'Status set by a person is kept');
            Assert.areEqual('Project Data', gap.Owner_Team__c, 'Owner team set by a person is kept');
            Assert.areEqual('Asked the data team', gap.Notes__c, 'Notes are never overwritten');
        }
    }

    @IsTest
    static void shouldCountARunOnce_WhenTheSameRunIsSyncedTwice() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertRun();
            EmburseDataGapService.GapReport gapReport = gapReportOf(new List<Map<String, Object>>{ gapMap('PROJECT_NOT_FOUND', 'P9', null, 3, 20) }, new List<String>());

            EmburseDataGapService.sync(run.Id, gapReport, System.now());
            EmburseDataGapService.sync(run.Id, gapReport, System.now());

            Assert.areEqual(1, gapByKey('PROJECT_NOT_FOUND|P9').Seen_In_Runs__c.intValue(), 'A run is counted once');
        }
    }

    @IsTest
    static void shouldReopenAResolvedGapAndLeaveAnIgnoredOne_WhenTheyAreSeenAgain() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Import_Run__c firstRun = insertRun();
            Emburse_Import_Run__c secondRun = insertRun();
            List<Map<String, Object>> gaps = new List<Map<String, Object>>{
                gapMap('RESOURCE_NOT_FOUND', '1', null, 1, 1), gapMap('RESOURCE_NOT_FOUND', '2', null, 1, 1)
            };
            EmburseDataGapService.sync(firstRun.Id, gapReportOf(gaps, new List<String>()), System.now().addDays(-1));
            Emburse_Data_Gap__c resolved = gapByKey('RESOURCE_NOT_FOUND|1');
            resolved.Status__c = 'Resolved';
            resolved.Resolution__c = 'Manual';
            resolved.Resolved_On__c = Date.today().addDays(-1);
            Emburse_Data_Gap__c ignored = gapByKey('RESOURCE_NOT_FOUND|2');
            ignored.Status__c = 'Ignored';
            update new List<Emburse_Data_Gap__c>{ resolved, ignored };

            // When
            Test.startTest();
            EmburseDataGapService.SyncResult result = EmburseDataGapService.sync(secondRun.Id, gapReportOf(gaps, new List<String>()), System.now());
            Test.stopTest();

            // Then
            Assert.areEqual(1, result.reopened, 'One gap reopened');
            Emburse_Data_Gap__c reopened = gapByKey('RESOURCE_NOT_FOUND|1');
            Assert.areEqual('Open', reopened.Status__c, 'Reopened');
            Assert.isNull(reopened.Resolution__c, 'Resolution cleared');
            Assert.isNull(reopened.Resolved_On__c, 'Resolved On cleared');
            Assert.areEqual(1, reopened.Reopen_Count__c.intValue(), 'Reopen count');
            Assert.areEqual('Ignored', gapByKey('RESOURCE_NOT_FOUND|2').Status__c, 'An Ignored gap stays Ignored');
        }
    }

    @IsTest
    static void shouldResolveOnlyOpenGapsThatTheRunCleared_WhenClearedKeysArrive() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given: four gaps from an earlier run: open, in progress, ignored, and one that is still a gap in this run
            Emburse_Import_Run__c firstRun = insertRun();
            Emburse_Import_Run__c secondRun = insertRun();
            EmburseDataGapService.sync(firstRun.Id, gapReportOf(new List<Map<String, Object>>{
                gapMap('RESOURCE_NOT_FOUND', 'A', null, 1, 1), gapMap('RESOURCE_NOT_FOUND', 'B', null, 1, 1),
                gapMap('RESOURCE_NOT_FOUND', 'C', null, 1, 1), gapMap('RESOURCE_NOT_FOUND', 'D', null, 1, 1)
            }, new List<String>()), System.now().addDays(-1));
            Emburse_Data_Gap__c inProgress = gapByKey('RESOURCE_NOT_FOUND|B');
            inProgress.Status__c = 'In progress';
            Emburse_Data_Gap__c ignored = gapByKey('RESOURCE_NOT_FOUND|C');
            ignored.Status__c = 'Ignored';
            update new List<Emburse_Data_Gap__c>{ inProgress, ignored };

            // When: this run still sees D, and proves A, B, C and an unknown key fixed
            Test.startTest();
            EmburseDataGapService.SyncResult result = EmburseDataGapService.sync(
                secondRun.Id,
                gapReportOf(
                    new List<Map<String, Object>>{ gapMap('RESOURCE_NOT_FOUND', 'D', null, 1, 1) },
                    new List<String>{ 'RESOURCE_NOT_FOUND|A', 'RESOURCE_NOT_FOUND|B', 'RESOURCE_NOT_FOUND|C', 'RESOURCE_NOT_FOUND|D', 'RESOURCE_NOT_FOUND|ZZZ' }
                ),
                System.now()
            );
            Test.stopTest();

            // Then
            Assert.areEqual(2, result.resolved, 'Open and In progress gaps are resolved');
            Emburse_Data_Gap__c a = gapByKey('RESOURCE_NOT_FOUND|A');
            Assert.areEqual('Resolved', a.Status__c, 'Open gap resolved');
            Assert.areEqual('Auto', a.Resolution__c, 'Resolved by the import');
            Assert.areEqual(Date.today(), a.Resolved_On__c, 'Resolved today');
            Assert.areEqual('Resolved', gapByKey('RESOURCE_NOT_FOUND|B').Status__c, 'In progress gap resolved');
            Assert.areEqual('Ignored', gapByKey('RESOURCE_NOT_FOUND|C').Status__c, 'Ignored gap untouched');
            Assert.areEqual('Open', gapByKey('RESOURCE_NOT_FOUND|D').Status__c, 'A key that is still a gap is never resolved');
            Assert.areEqual(4, [SELECT COUNT() FROM Emburse_Data_Gap__c], 'No record for the unknown cleared key');
        }
    }

    @IsTest
    static void shouldLeaveOpenGapsOpen_WhenTheyAreNotSeenAndNotCleared() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c firstRun = insertRun();
            Emburse_Import_Run__c secondRun = insertRun();
            EmburseDataGapService.sync(firstRun.Id, gapReportOf(new List<Map<String, Object>>{ gapMap('PROJECT_NOT_FOUND', 'P9', null, 3, 20) }, new List<String>()), System.now().addDays(-20));

            EmburseDataGapService.sync(secondRun.Id, gapReportOf(new List<Map<String, Object>>(), new List<String>()), System.now());

            Emburse_Data_Gap__c gap = gapByKey('PROJECT_NOT_FOUND|P9');
            Assert.areEqual('Open', gap.Status__c, 'Not seen is not proof of a fix');
            Assert.areEqual(firstRun.Id, gap.Last_Run__c, 'Last run unchanged');
            Assert.isTrue([SELECT Stale__c FROM Emburse_Data_Gap__c WHERE Id = :gap.Id].Stale__c, 'Open and not seen for 14 days is Stale');
        }
    }

    @IsTest
    static void shouldHandleManyGapsInOneRun_WhenMoreThanOneBatchOfRecordsArrives() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertRun();
            List<Map<String, Object>> gaps = new List<Map<String, Object>>();
            for (Integer i = 0; i < 251; i++) {
                gaps.add(gapMap('RESOURCE_NOT_FOUND', String.valueOf(5000 + i), null, 1, 1));
            }

            Test.startTest();
            EmburseDataGapService.SyncResult result = EmburseDataGapService.sync(run.Id, gapReportOf(gaps, new List<String>()), System.now());
            Test.stopTest();

            Assert.areEqual(251, result.created, 'All gaps created');
            Assert.areEqual(251, [SELECT COUNT() FROM Emburse_Data_Gap__c], 'All gaps stored');
            Assert.areEqual(0, result.deferred, 'Nothing deferred');
        }
    }

    @IsTest
    static void shouldDoNothingAndSayWhy_WhenTheUserLacksTheCustomPermission() {
        // Given: a user with no Emburse permission set
        Emburse_Import_Run__c run;
        System.runAs(EmburseImportTestDataFactory.runner()) {
            run = insertRun();
        }
        EmburseDataGapService.GapReport gapReport = gapReportOf(new List<Map<String, Object>>{ gapMap('PROJECT_NOT_FOUND', 'P9', null, 3, 20) }, new List<String>());

        // When
        EmburseDataGapService.SyncResult result;
        System.runAs(EmburseImportTestDataFactory.getUser(EmburseImportTestDataFactory.NONE_ALIAS)) {
            result = EmburseDataGapService.sync(run.Id, gapReport, System.now());
        }

        // Then
        Assert.isNotNull(result.errorText, 'The reason is returned');
        Assert.isTrue(result.errorText.contains('custom permission'), 'The reason names the custom permission');
        Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Data_Gap__c], 'Nothing was written');
    }

    @IsTest
    static void shouldDoNothing_WhenTheReportHasNoGaps() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Emburse_Import_Run__c run = insertRun();

            EmburseDataGapService.SyncResult result = EmburseDataGapService.sync(run.Id, new EmburseDataGapService.GapReport(), System.now());

            Assert.isNull(result.errorText, 'No error');
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Data_Gap__c], 'Nothing written for a report without gaps');
        }
    }

    // ---------------------------------------------------------------- purge

    @IsTest
    static void shouldDeleteOnlyOldResolvedGaps_WhenPurgeRuns() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            Emburse_Data_Gap__c resolvedOld = new Emburse_Data_Gap__c(Gap_Key__c = 'PROJECT_NOT_FOUND|OLD', Gap_Type__c = 'PROJECT_NOT_FOUND', Status__c = 'Resolved', Resolved_On__c = Date.today().addDays(-100));
            Emburse_Data_Gap__c resolvedRecent = new Emburse_Data_Gap__c(Gap_Key__c = 'PROJECT_NOT_FOUND|NEW', Gap_Type__c = 'PROJECT_NOT_FOUND', Status__c = 'Resolved', Resolved_On__c = Date.today().addDays(-10));
            Emburse_Data_Gap__c openOld = new Emburse_Data_Gap__c(Gap_Key__c = 'PROJECT_NOT_FOUND|OPEN', Gap_Type__c = 'PROJECT_NOT_FOUND', Status__c = 'Open', First_Seen__c = System.now().addDays(-300));
            Emburse_Data_Gap__c ignoredOld = new Emburse_Data_Gap__c(Gap_Key__c = 'PROJECT_NOT_FOUND|IGN', Gap_Type__c = 'PROJECT_NOT_FOUND', Status__c = 'Ignored', First_Seen__c = System.now().addDays(-300));
            insert new List<Emburse_Data_Gap__c>{ resolvedOld, resolvedRecent, openOld, ignoredOld };

            // When
            Test.startTest();
            Database.executeBatch(new EmburseDataGapPurgeBatch(), 200);
            Test.stopTest();

            // Then
            Set<Id> remaining = new Map<Id, Emburse_Data_Gap__c>([SELECT Id FROM Emburse_Data_Gap__c]).keySet();
            Assert.isFalse(remaining.contains(resolvedOld.Id), 'A gap resolved more than 90 days ago is deleted');
            Assert.isTrue(remaining.contains(resolvedRecent.Id), 'A recently resolved gap is kept');
            Assert.isTrue(remaining.contains(openOld.Id), 'An Open gap is never deleted');
            Assert.isTrue(remaining.contains(ignoredOld.Id), 'An Ignored gap is never deleted');
            Assert.areEqual(3, remaining.size(), 'Exactly three gaps remain');
        }
    }

    @IsTest
    static void shouldAssignProjectDataTeam_WhenGapIsAboutTheRevenueMilestone() {
        Assert.areEqual('Project Data', EmburseDataGapService.OWNER_TEAM_BY_TYPE.get('MILESTONE_NOT_FOUND'), 'Milestone not found');
        Assert.areEqual('Project Data', EmburseDataGapService.OWNER_TEAM_BY_TYPE.get('MILESTONE_KEY_INVALID'), 'Allocation key is not an Id');
        Assert.areEqual('Project Data', EmburseDataGapService.OWNER_TEAM_BY_TYPE.get('MILESTONE_CLOSED'), 'Milestone closed for expense entry');
    }
}
