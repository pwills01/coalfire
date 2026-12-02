/**
 * Tests of EmburseImportScheduler (CRTN-234/245). Written locally; NOT executed (no org call was made).
 * The Callout queueable that the scheduler enqueues runs at Test.stopTest(), so the mock is always set.
 */
@IsTest
private class EmburseImportSchedulerTest {

    @TestSetup
    static void grantAccess() {
        EmburseImportTestDataFactory.grantRunnerAccess();
    }

    private static void setAcceptingMock() {
        Test.setMock(HttpCalloutMock.class, new EmburseImportTestDataFactory.MockResponse(202, '{"runId":"mule-run-1","status":"QUEUED"}'));
    }

    @IsTest
    static void shouldCreateNoRun_WhenSettingDisabled() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(false, null, null);

            // When
            Test.startTest();
            new EmburseImportScheduler().execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            // Then
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'A disabled schedule creates no Run');
            Assert.areEqual(0, queued, 'and enqueues nothing');
    
        }
    }

    @IsTest
    static void shouldCreateNoRun_WhenTodayIsNotInDaysOfWeek() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            String tomorrow = EmburseImportScheduler.dayCode(Date.today().addDays(1));
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, tomorrow, null);

            // When
            Test.startTest();
            new EmburseImportScheduler().execute(null);
            Test.stopTest();

            // Then
            Assert.areEqual(0, [SELECT COUNT() FROM Emburse_Import_Run__c], 'No Run on a day that is not allowed');
    
        }
    }

    @IsTest
    static void shouldCreateScheduledRunAndEnqueueCallout_WhenEnabledAndDayAllowed() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            setAcceptingMock();
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(
                true, EmburseImportScheduler.dayCode(Date.today()), null
            );

            // When
            Test.startTest();
            new EmburseImportScheduler().execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            // Then
            List<Emburse_Import_Run__c> runs = [SELECT Trigger__c, Dry_Run__c, Lookback_Days__c, Run_Id__c, Status__c FROM Emburse_Import_Run__c];
            Assert.areEqual(1, queued, 'The callout queueable is enqueued');
            Assert.areEqual(1, runs.size(), 'One Run is created');
            Assert.areEqual('SCHEDULED', runs[0].Trigger__c, 'Trigger is SCHEDULED');
            Assert.isTrue(runs[0].Dry_Run__c, 'Dry run comes from the setting');
            Assert.areEqual(90, runs[0].Lookback_Days__c.intValue(), 'Look-back comes from the setting');
            Assert.areEqual('mule-run-1', runs[0].Run_Id__c, 'The callout job stored the Mule run id');
    
        }
    }

    @IsTest
    static void shouldRunEveryDay_WhenDaysOfWeekBlank() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            setAcceptingMock();
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, '  ', null);

            Test.startTest();
            new EmburseImportScheduler().execute(null);
            Test.stopTest();

            Assert.areEqual(1, [SELECT COUNT() FROM Emburse_Import_Run__c], 'Blank days means every day');
    
        }
    }

    @IsTest
    static void shouldRecordConflictRun_WhenAnotherRunIsActive() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            // Given
            EmburseImportTestDataFactory.insertRuns(1, 'RUNNING');
            EmburseImportService.settingsOverride = EmburseImportTestDataFactory.buildSettings(true, null, null);

            // When
            Test.startTest();
            new EmburseImportScheduler().execute(null);
            Integer queued = Limits.getQueueableJobs();
            Test.stopTest();

            // Then
            List<Emburse_Import_Run__c> conflict = [SELECT Status__c, Error_Text__c, Finished_At__c FROM Emburse_Import_Run__c WHERE Trigger__c = 'SCHEDULED'];
            Assert.areEqual(0, queued, 'No callout is enqueued');
            Assert.areEqual(1, conflict.size(), 'The skipped run is visible as a record');
            Assert.areEqual('CONFLICT', conflict[0].Status__c, 'Status CONFLICT');
            Assert.isNotNull(conflict[0].Finished_At__c, 'A final record has a finish time');
    
        }
    }

    @IsTest
    static void shouldReturnWeekdayCode_WhenGivenKnownDates() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Assert.areEqual('TUE', EmburseImportScheduler.dayCode(Date.newInstance(2026, 11, 24)), '2026-11-24 is a Tuesday');
            Assert.areEqual('SUN', EmburseImportScheduler.dayCode(Date.newInstance(2026, 11, 22)), '2026-11-22 is a Sunday');
            Assert.areEqual('SAT', EmburseImportScheduler.dayCode(Date.newInstance(2026, 11, 28)), '2026-11-28 is a Saturday');
    
        }
    }

    @IsTest
    static void shouldFilterDays_WhenListGiven() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Date tuesday = Date.newInstance(2026, 11, 24);
            Assert.isTrue(EmburseImportScheduler.isDayAllowed('mon, tue', tuesday), 'Case insensitive match');
            Assert.isFalse(EmburseImportScheduler.isDayAllowed('MON,WED', tuesday), 'Not in the list');
            Assert.isTrue(EmburseImportScheduler.isDayAllowed(null, tuesday), 'Blank allows every day');
            try {
                EmburseImportScheduler.isDayAllowed('MON,FUNDAY', tuesday);
                Assert.fail('Expected EmburseImportException');
            } catch (EmburseImportException e) {
                Assert.isTrue(e.getMessage().contains('Days of week'), 'Message names the field');
            }
    
        }
    }

    @IsTest
    static void shouldBuildCron_ForEveryDaySomeDaysAndInvalidInput() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Assert.areEqual('0 0 10 * * ?', EmburseImportScheduler.buildCron(10, 0, null), 'Every day');
            Assert.areEqual('0 0 10 * * ?', EmburseImportScheduler.buildCron(10, 0, 'SUN,MON,TUE,WED,THU,FRI,SAT'), 'All seven days is every day');
            Assert.areEqual('0 30 9 ? * MON,TUE', EmburseImportScheduler.buildCron(9, 30, 'tue, mon'), 'Days are ordered and upper-cased');
            assertCronFails(24, 0, null, 'Hour');
            assertCronFails(10, 60, null, 'Minute');
            assertCronFails(null, 0, null, 'Hour');
            assertCronFails(10, 0, 'XYZ', 'Days of week');
    
        }
    }

    @IsTest
    static void shouldParseCron_ForEveryDaySomeDaysAndUnusableInput() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            EmburseImportScheduler.CronParts everyDay = EmburseImportScheduler.parseCron('0 0 8 * * ?');
            Assert.areEqual(8, everyDay.hour, 'Hour');
            Assert.areEqual(0, everyDay.minute, 'Minute');
            Assert.areEqual('SUN,MON,TUE,WED,THU,FRI,SAT', everyDay.days, 'Every day gives all seven codes');

            EmburseImportScheduler.CronParts someDays = EmburseImportScheduler.parseCron('0 30 9 ? * MON,TUE');
            Assert.areEqual(9, someDays.hour, 'Hour of the day list');
            Assert.areEqual(30, someDays.minute, 'Minute of the day list');
            Assert.areEqual('MON,TUE', someDays.days, 'Listed days');

            Assert.isNull(EmburseImportScheduler.parseCron(null), 'Blank is not usable');
            Assert.isNull(EmburseImportScheduler.parseCron('0 */5 * * * ?'), 'Interval expressions are not usable');
            Assert.isNull(EmburseImportScheduler.parseCron('0 0 8 ? * XYZ'), 'Unknown day code is not usable');
        }
    }

    @IsTest
    static void shouldReplaceJobAndUnschedule_WhenScheduledTwice() {
        System.runAs(EmburseImportTestDataFactory.runner()) {
            Test.startTest();
            EmburseImportScheduler.schedule(10, 0);
            Assert.areEqual(1, EmburseImportScheduler.findJobs().size(), 'One job after the first schedule');

            EmburseImportScheduler.schedule(11, 5, 'MON');
            List<CronTrigger> jobs = EmburseImportScheduler.findJobs();
            Assert.areEqual(1, jobs.size(), 'The old job was aborted, not duplicated');
            Assert.areEqual('0 5 11 ? * MON', jobs[0].CronExpression, 'New cron expression');

            Assert.areEqual(1, EmburseImportScheduler.unschedule(), 'One job aborted');
            Assert.areEqual(0, EmburseImportScheduler.findJobs().size(), 'No job left');
            Test.stopTest();
    
        }
    }

    private static void assertCronFails(Integer hour, Integer minute, String days, String expectedFragment) {
        try {
            EmburseImportScheduler.buildCron(hour, minute, days);
            Assert.fail('Expected EmburseImportException for ' + hour + ':' + minute + ' ' + days);
        } catch (EmburseImportException e) {
            Assert.isTrue(e.getMessage().contains(expectedFragment), 'Unexpected message: ' + e.getMessage());
        }
    }
}
