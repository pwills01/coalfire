/**
 * Tests of EmburseProjectSyncScheduler (CRTN-265/246): cron registration, re-scheduling, unscheduling, day rules and
 * the daily execute() (disabled, wrong day, normal run, active run).
 */
@IsTest
private with sharing class EmburseProjectSyncSchedulerTest {

    private static final List<String> DAY_CODES = new List<String>{ 'SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT' };

    @TestSetup
    static void setup() {
        EmburseProjectSyncTestDataFactory.createUsers();
    }

    /** 1900-01-07 was a Sunday. */
    private static Integer todayIndex() {
        return Math.mod(Date.newInstance(1900, 1, 7).daysBetween(Date.today()), 7);
    }

    private static String todayCode() {
        return DAY_CODES[todayIndex()];
    }

    private static String otherDayCode() {
        return DAY_CODES[Math.mod(todayIndex() + 1, 7)];
    }

    private static Integer countRuns(String triggerType) {
        return [SELECT COUNT() FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = :triggerType];
    }

    // ---------------------------------------------------------------- schedule and unschedule

    @IsTest
    static void shouldRegisterDailyJob_WhenScheduled() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            // A scheduled job also fires at the end of a test: keep its execute() a no-op.
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
            Test.startTest();
            Id jobId = EmburseProjectSyncScheduler.schedule(5, 0);
            Test.stopTest();

            List<CronTrigger> jobs = EmburseProjectSyncScheduler.findJobs();
            Assert.areEqual(1, jobs.size(), 'One job under the fixed name');
            Assert.areEqual(jobId, jobs[0].Id, 'Returned id is the job');
            Assert.areEqual('0 0 5 * * ?', jobs[0].CronExpression, 'Every day at 05:00');
        }
    }

    @IsTest
    static void shouldReplaceJob_WhenScheduledAgain() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            // A scheduled job also fires at the end of a test: keep its execute() a no-op.
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
            EmburseProjectSyncScheduler.schedule(5, 0);

            Test.startTest();
            EmburseProjectSyncScheduler.schedule(6, 30);
            Test.stopTest();

            List<CronTrigger> jobs = EmburseProjectSyncScheduler.findJobs();
            Assert.areEqual(1, jobs.size(), 'The old job is aborted, not duplicated');
            Assert.areEqual('0 30 6 * * ?', jobs[0].CronExpression, 'New time');
        }
    }

    @IsTest
    static void shouldRestrictDays_WhenDaysAreGiven() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            // A scheduled job also fires at the end of a test: keep its execute() a no-op.
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
            Test.startTest();
            EmburseProjectSyncScheduler.schedule(5, 0, 'MON,FRI');
            Test.stopTest();

            Assert.areEqual('0 0 5 ? * MON,FRI', EmburseProjectSyncScheduler.findJobs()[0].CronExpression, 'Cron has the days');
        }
    }

    @IsTest
    static void shouldAbortJob_WhenUnscheduled() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            // A scheduled job also fires at the end of a test: keep its execute() a no-op.
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
            EmburseProjectSyncScheduler.schedule(5, 0);

            Integer aborted = EmburseProjectSyncScheduler.unschedule();

            Assert.areEqual(1, aborted, 'One job aborted');
            Assert.areEqual(0, EmburseProjectSyncScheduler.findJobs().size(), 'No job left');
            Assert.areEqual(0, EmburseProjectSyncScheduler.unschedule(), 'Nothing to abort the second time');
        }
    }

    @IsTest
    static void shouldKeepExistingJob_WhenTimeIsInvalid() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            // A scheduled job also fires at the end of a test: keep its execute() a no-op.
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);
            EmburseProjectSyncScheduler.schedule(5, 0);

            try {
                EmburseProjectSyncScheduler.schedule(24, 0);
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isTrue(e.getMessage().contains('Hour'), 'Message names the hour');
            }

            Assert.areEqual(1, EmburseProjectSyncScheduler.findJobs().size(), 'The valid job is not aborted by a bad request');
        }
    }

    @IsTest
    static void shouldThrow_WhenDayCodeIsUnknown() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            try {
                EmburseProjectSyncScheduler.schedule(5, 0, 'XXX');
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isNotNull(e.getMessage(), 'Message from the day parser');
            }
        }
    }

    // ---------------------------------------------------------------- day rule

    @IsTest
    static void shouldAllowEveryDay_WhenDaysAreBlank() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.isTrue(EmburseProjectSyncScheduler.isDayAllowed(null, Date.today()), 'Null means every day');
            Assert.isTrue(EmburseProjectSyncScheduler.isDayAllowed('', Date.today()), 'Blank means every day');
        }
    }

    @IsTest
    static void shouldAllowToday_WhenTodayIsListed() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            Assert.isTrue(EmburseProjectSyncScheduler.isDayAllowed(todayCode(), Date.today()), 'Listed day');
            Assert.isFalse(EmburseProjectSyncScheduler.isDayAllowed(otherDayCode(), Date.today()), 'Other day');
        }
    }

    @IsTest
    static void shouldThrow_WhenSettingHasUnknownDayCode() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            try {
                EmburseProjectSyncScheduler.isDayAllowed('MON,XXX', Date.today());
                Assert.fail('Expected EmburseProjectSyncException');
            } catch (EmburseProjectSyncException e) {
                Assert.isNotNull(e.getMessage(), 'Message from the day parser');
            }
        }
    }

    // ---------------------------------------------------------------- execute

    @IsTest
    static void shouldDoNothing_WhenSyncIsDisabled() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(false, null, null);

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                new EmburseProjectSyncScheduler().execute(null);
                Test.stopTest();
            }

            Assert.areEqual(0, countRuns('SCHEDULED'), 'The master switch stops the run');
        }
    }

    @IsTest
    static void shouldDoNothing_WhenTodayIsNotAnAllowedDay() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, otherDayCode(), null);

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                new EmburseProjectSyncScheduler().execute(null);
                Test.stopTest();
            }

            Assert.areEqual(0, countRuns('SCHEDULED'), 'The day filter stops the run');
        }
    }

    @IsTest
    static void shouldCreateAndStartAllModeRun_WhenEnabledOnAllowedDay() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, todayCode(), null);
            EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"mule-sched"}'));

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                new EmburseProjectSyncScheduler().execute(null);
                Test.stopTest();
            }

            Emburse_Project_Sync_Run__c run = [SELECT Mode__c, Dry_Run__c, Run_Id__c, Status__c FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'SCHEDULED'];
            Assert.areEqual('ALL', run.Mode__c, 'The daily run covers every milestone');
            Assert.isTrue(run.Dry_Run__c, 'Dry run follows the setting default');
            Assert.areEqual('mule-sched', run.Run_Id__c, 'The queued callout started the run in Mule');
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(EmburseProjectSyncTestDataFactory.capturedRequests[0].getBody());
            Assert.areEqual('SCHEDULED', body.get('trigger'), 'Mule trigger');
        }
    }

    @IsTest
    static void shouldRecordConflictWithoutCallout_WhenAnotherRunIsActive() {
        System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
            EmburseProjectSyncService.settingsOverride = EmburseProjectSyncTestDataFactory.buildSettings(true, null, null);
            EmburseProjectSyncTestDataFactory.capturedRequests = new List<HttpRequest>();
            EmburseProjectSyncTestDataFactory.insertRun('RUNNING', 'MANUAL', 'ALL', false);
            Test.setMock(HttpCalloutMock.class, new EmburseProjectSyncTestDataFactory.MockResponse(202, '{"runId":"never"}'));

            System.runAs(EmburseProjectSyncTestDataFactory.runner()) {
                Test.startTest();
                new EmburseProjectSyncScheduler().execute(null);
                Test.stopTest();
            }

            Emburse_Project_Sync_Run__c run = [SELECT Status__c, Error_Text__c FROM Emburse_Project_Sync_Run__c WHERE Trigger__c = 'SCHEDULED'];
            Assert.areEqual('CONFLICT', run.Status__c, 'A visible record instead of a silent skip');
            Assert.isTrue(run.Error_Text__c.contains('another project sync is still active'), 'Error text');
            Assert.areEqual(0, EmburseProjectSyncTestDataFactory.capturedRequests.size(), 'No callout');
        }
    }
}
