/**
 * Daily trigger of the Emburse to Certinia expense import (CRTN-234/245).
 *
 * A Schedulable cannot call out, so execute() only decides whether to run, creates the Run record (SCHEDULED) and
 * enqueues EmburseImportCallout. Salesforce cannot edit a scheduled job, so schedule() and unschedule() abort and
 * re-create it under one fixed job name. The job runs in the time zone of the user who scheduled it: schedule it
 * with the dedicated admin user whose time zone is America/New_York so that 10:00 follows daylight saving time.
 *
 * Two guards apply on each firing: the cron of the job (time and days chosen in the console) and the setting record
 * Emburse_Import_Setting.Default (Enabled master switch and Days_Of_Week__c).
 */
public with sharing class EmburseImportScheduler implements Schedulable {

    /** Fixed name of the scheduled job. */
    public static final String JOB_NAME = 'Emburse Import Daily Run';

    private static final List<String> DAY_CODES = new List<String>{ 'SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT' };
    // 1900-01-07 was a Sunday: the day count from it modulo 7 gives the weekday without any locale dependency.
    private static final Date SUNDAY_ANCHOR = Date.newInstance(1900, 1, 7);

    /**
     * Entry point of the scheduled job.
     * @param context scheduler context (unused)
     */
    public void execute(SchedulableContext context) {
        EmburseImportService.Settings settings = EmburseImportService.getSettings();
        if (settings.enabled != true) {
            return;
        }
        if (!isDayAllowed(settings.daysOfWeek, Date.today())) {
            return;
        }

        Id activeRunId = EmburseImportService.findActiveRunId();
        Emburse_Import_Run__c run = EmburseImportService.createRun(
            EmburseImportService.TRIGGER_SCHEDULED, settings.defaultDryRun, settings.lookbackDays, null, null, null,
            null, settings.scheduledLineStatuses
        );
        if (activeRunId != null) {
            // Visible record instead of a silent skip; Mule would answer 409 anyway.
            EmburseImportService.markFinal(
                run, EmburseImportService.STATUS_CONFLICT,
                'Scheduled run skipped: another run is still active.'
            );
            EmburseImportService.saveRun(run);
            EmburseImportService.notifyIfNeeded(run);
            return;
        }
        System.enqueueJob(new EmburseImportCallout(run.Id, 1));
    }

    /**
     * Schedules the job every day at the given time (the day filter is the setting record).
     * @param cronHour hour 0 to 23, in the time zone of the current user
     * @param cronMinute minute 0 to 59
     * @return Id of the new CronTrigger
     * @throws EmburseImportException for an invalid time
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
     * @throws EmburseImportException for an invalid time or day code
     */
    public static Id schedule(Integer cronHour, Integer cronMinute, String days) {
        String cron = buildCron(cronHour, cronMinute, days);
        unschedule();
        return System.schedule(JOB_NAME, cron, new EmburseImportScheduler());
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

    /** Time and days read back from a cron expression built by buildCron. */
    public class CronParts {
        public Integer hour;
        public Integer minute;
        /** Comma separated day codes in week order; every day gives all seven codes. */
        public String days;
    }

    /**
     * Reads back the hour, minute and days of a cron expression of the form built by buildCron, so the console can
     * show what is scheduled right now. The time is in the time zone of the job.
     * @param cron for example 0 0 10 * * ? or 0 30 9 ? * MON,TUE
     * @return the parts, or null when the expression is blank or not in that form
     */
    public static CronParts parseCron(String cron) {
        if (String.isBlank(cron)) {
            return null;
        }
        List<String> tokens = cron.trim().split('\\s+');
        if (tokens.size() < 6 || !tokens[1].isNumeric() || !tokens[2].isNumeric()) {
            return null;
        }
        CronParts parts = new CronParts();
        parts.minute = Integer.valueOf(tokens[1]);
        parts.hour = Integer.valueOf(tokens[2]);
        String dayToken = tokens[5];
        if (dayToken == '?' || dayToken == '*') {
            parts.days = String.join(DAY_CODES, ',');
        } else {
            try {
                parts.days = String.join(normalizeDays(dayToken), ',');
            } catch (EmburseImportException e) {
                return null;
            }
        }
        return parts;
    }

    /**
     * Builds the Salesforce cron expression: seconds minutes hours day-of-month month day-of-week.
     * @param cronHour hour 0 to 23
     * @param cronMinute minute 0 to 59
     * @param days comma separated day codes, or blank for every day
     * @return the cron expression
     * @throws EmburseImportException for an invalid time or day code
     */
    public static String buildCron(Integer cronHour, Integer cronMinute, String days) {
        if (cronHour == null || cronHour < 0 || cronHour > 23) {
            throw new EmburseImportException('Hour must be between 0 and 23.');
        }
        if (cronMinute == null || cronMinute < 0 || cronMinute > 59) {
            throw new EmburseImportException('Minute must be between 0 and 59.');
        }
        List<String> codes = normalizeDays(days);
        String timePart = '0 ' + cronMinute + ' ' + cronHour;
        if (codes.isEmpty() || codes.size() == DAY_CODES.size()) {
            return timePart + ' * * ?';
        }
        return timePart + ' ? * ' + String.join(codes, ',');
    }

    /**
     * @param days comma, semicolon or blank separated day codes (case insensitive)
     * @return valid day codes in week order starting on SUN; empty list for blank input
     * @throws EmburseImportException for an unknown code
     */
    public static List<String> normalizeDays(String days) {
        Set<String> wanted = new Set<String>();
        if (String.isNotBlank(days)) {
            for (String token : days.split('[,;\\s]+')) {
                String code = token.trim().toUpperCase('en_US');
                if (String.isEmpty(code)) {
                    continue;
                }
                if (!DAY_CODES.contains(code)) {
                    throw new EmburseImportException('Days of week must be a list of MON, TUE, WED, THU, FRI, SAT, SUN.');
                }
                wanted.add(code);
            }
        }
        List<String> ordered = new List<String>();
        for (String code : DAY_CODES) {
            if (wanted.contains(code)) {
                ordered.add(code);
            }
        }
        return ordered;
    }

    /**
     * @param day a date
     * @return SUN, MON, TUE, WED, THU, FRI or SAT, independent of the user locale
     */
    public static String dayCode(Date day) {
        Integer offset = Math.mod(Math.mod(SUNDAY_ANCHOR.daysBetween(day), 7) + 7, 7);
        return DAY_CODES[offset];
    }

    /**
     * @param daysOfWeek the Days_Of_Week__c setting; blank means every day
     * @param day the date to check
     * @return true when the day is allowed
     * @throws EmburseImportException for an unknown code in the setting
     */
    public static Boolean isDayAllowed(String daysOfWeek, Date day) {
        List<String> codes = normalizeDays(daysOfWeek);
        return codes.isEmpty() || codes.contains(dayCode(day));
    }
}
