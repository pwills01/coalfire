/**
 * Daily trigger of the Certinia to Emburse project (allocation) sync (CRTN-265/246, TDD-INT-003). Backend only: there
 * is no console control for it. An administrator starts it once per org from the Developer Console (anonymous Apex):
 *
 *   EmburseProjectSyncScheduler.schedule(5, 0);   // 05:00 in the time zone of the user who runs this line
 *   EmburseProjectSyncScheduler.unschedule();     // stops it
 *
 * A Schedulable cannot call out, so execute() only decides whether to run, creates the Run record (SCHEDULED, mode ALL)
 * and enqueues EmburseProjectSyncCallout. It also starts the retention purge (EmburseProjectSyncPurgeBatch) once a
 * day. Salesforce cannot edit a scheduled job, so schedule() and unschedule() abort and re-create it under one fixed
 * job name. The job runs in the time zone of the user who scheduled it: use the dedicated admin user whose time zone
 * is America/New_York so that the time follows daylight saving time.
 *
 * Two guards apply on each firing: the cron of the job (time and days chosen when scheduling) and the setting record
 * Emburse_Project_Sync_Setting.Default (Enabled master switch and Days_Of_Week__c). The cron and day helpers are the
 * ones of EmburseImportScheduler; their errors are rethrown as EmburseProjectSyncException.
 */
public with sharing class EmburseProjectSyncScheduler implements Schedulable {

    /** Fixed name of the scheduled job. */
    public static final String JOB_NAME = 'Emburse Project Sync Daily Run';

    /** Records per chunk of the purge job. */
    private static final Integer PURGE_BATCH_SIZE = 200;

    /**
     * Entry point of the scheduled job.
     * @param context scheduler context (unused)
     */
    public void execute(SchedulableContext context) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncService.getSettings();
        if (settings.enabled != true) {
            return;
        }
        startPurge(settings);
        if (!isDayAllowed(settings.daysOfWeek, Date.today())) {
            return;
        }

        Id activeRunId = EmburseProjectSyncService.findActiveRunId();
        Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.createRun(
            EmburseProjectSyncService.TRIGGER_SCHEDULED, settings.defaultDryRun,
            EmburseProjectSyncService.MODE_ALL, null, null
        );
        if (activeRunId != null) {
            // Visible record instead of a silent skip; Mule would answer 409 anyway.
            EmburseProjectSyncService.markFinal(
                run, EmburseProjectSyncService.STATUS_CONFLICT,
                'Scheduled run skipped: another project sync is still active.'
            );
            EmburseProjectSyncService.saveRun(run);
            EmburseProjectSyncService.notifyIfNeeded(run);
            return;
        }
        System.enqueueJob(new EmburseProjectSyncCallout(run.Id, 1));
    }

    /**
     * Best effort: a full batch queue must not stop the sync; the purge is tried again the next day.
     */
    private static void startPurge(EmburseProjectSyncService.Settings settings) {
        try {
            Database.executeBatch(new EmburseProjectSyncPurgeBatch(settings.retentionDays), PURGE_BATCH_SIZE);
        } catch (System.AsyncException e) {
            return;
        }
    }

    /**
     * Schedules the job every day at the given time (the day filter is the setting record).
     * @param cronHour hour 0 to 23, in the time zone of the current user
     * @param cronMinute minute 0 to 59
     * @return Id of the new CronTrigger
     * @throws EmburseProjectSyncException for an invalid time
     */
    public static Id schedule(Integer cronHour, Integer cronMinute) {
        return schedule(cronHour, cronMinute, null);
    }

    /**
     * Aborts the existing job and schedules a new one on the given days.
     * @param cronHour hour 0 to 23, in the time zone of the current user
     * @param cronMinute minute 0 to 59
     * @param days comma separated MON,TUE,...; blank or all seven means every day
     * @return Id of the new CronTrigger
     * @throws EmburseProjectSyncException for an invalid time or day code
     */
    public static Id schedule(Integer cronHour, Integer cronMinute, String days) {
        String cron;
        try {
            cron = EmburseImportScheduler.buildCron(cronHour, cronMinute, days);
        } catch (EmburseImportException e) {
            throw new EmburseProjectSyncException(e.getMessage(), e);
        }
        unschedule();
        return System.schedule(JOB_NAME, cron, new EmburseProjectSyncScheduler());
    }

    /**
     * Aborts every scheduled job named JOB_NAME.
     * @return number of jobs aborted
     */
    public static Integer unschedule() {
        List<CronTrigger> jobs = findJobs();
        for (CronTrigger job : jobs) {
            System.abortJob(job.Id);
        }
        return jobs.size();
    }

    /**
     * Same as findJobs for display only: a user who cannot read CronTrigger sees "no job" instead of an error.
     * @return zero or one CronTrigger
     */
    public static List<CronTrigger> findJobsOrEmpty() {
        try {
            return findJobs();
        } catch (System.QueryException e) {
            return new List<CronTrigger>();
        }
    }

    /**
     * Finds the scheduled job. CronTrigger is a setup object: queried in system mode, no record data is exposed.
     * @return zero or one CronTrigger
     */
    public static List<CronTrigger> findJobs() {
        return [
            SELECT Id, CronExpression, NextFireTime, State, TimeZoneSidKey
            FROM CronTrigger
            WHERE CronJobDetail.Name = :JOB_NAME
        ];
    }

    /**
     * @param daysOfWeek the Days_Of_Week__c setting; blank means every day
     * @param day the date to check
     * @return true when the day is allowed
     * @throws EmburseProjectSyncException for an unknown code in the setting
     */
    public static Boolean isDayAllowed(String daysOfWeek, Date day) {
        try {
            return EmburseImportScheduler.isDayAllowed(daysOfWeek, day);
        } catch (EmburseImportException e) {
            throw new EmburseProjectSyncException(e.getMessage(), e);
        }
    }
}
