/**
 * Daily job that starts EmburseImportPurgeBatch (CRTN-234/245, 2026-11-30): removes old Emburse import run records.
 * A separate job from the import schedule, so it can be aborted or moved on its own. Salesforce cannot edit a
 * scheduled job, so schedule() and unschedule() abort and re-create it under one fixed name. The job runs as, and in
 * the time zone of, the user who scheduled it; that user must be able to delete runs (a System Administrator).
 *
 * Start it once per org (Developer Console, anonymous Apex): EmburseImportPurgeScheduler.schedule(3, 0);
 * Stop it: EmburseImportPurgeScheduler.unschedule();
 */
public with sharing class EmburseImportPurgeScheduler implements Schedulable {

    /** Fixed name of the scheduled job. */
    public static final String JOB_NAME = 'Emburse Import Purge';

    /** Records per chunk of the purge job. */
    private static final Integer BATCH_SIZE = 200;

    /**
     * Entry point of the scheduled job: starts the purge batch with the standard retention.
     * @param context scheduler context (unused)
     */
    public void execute(SchedulableContext context) {
        Database.executeBatch(new EmburseImportPurgeBatch(), BATCH_SIZE);
        Database.executeBatch(new EmburseDataGapPurgeBatch(), BATCH_SIZE); // CRTN-234/245 2026-12-04: Resolved data gaps older than 90 days
    }

    /**
     * Aborts the existing job and schedules a new one every day at the given time.
     * @param cronHour hour 0 to 23, in the time zone of the current user
     * @param cronMinute minute 0 to 59
     * @return Id of the new CronTrigger
     * @throws EmburseImportException for an invalid time
     */
    public static Id schedule(Integer cronHour, Integer cronMinute) {
        if (cronHour == null || cronHour < 0 || cronHour > 23) {
            throw new EmburseImportException('Hour must be between 0 and 23.');
        }
        if (cronMinute == null || cronMinute < 0 || cronMinute > 59) {
            throw new EmburseImportException('Minute must be between 0 and 59.');
        }
        unschedule();
        String cron = '0 ' + cronMinute + ' ' + cronHour + ' * * ?';
        return System.schedule(JOB_NAME, cron, new EmburseImportPurgeScheduler());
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
     * @return the scheduled purge job (zero or one CronTrigger); a setup object, queried in system mode
     */
    public static List<CronTrigger> findJobs() {
        return [
            SELECT Id, CronExpression, NextFireTime, State, TimeZoneSidKey
            FROM CronTrigger
            WHERE CronJobDetail.Name = :JOB_NAME
        ];
    }
}
