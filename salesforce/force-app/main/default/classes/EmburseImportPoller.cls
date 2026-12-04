/**
 * Queueable that polls Mule for the run report: GET callout:Mule_Integration_API + Mule_Path__c + '/' + runId (CRTN-234/245).
 *
 * Each poll copies status, counts and exceptions into the Run. A run that is not final is polled again by this
 * class itself, two minutes later (System.enqueueJob with a delay), until Max_Poll_Attempts__c; then the status is
 * set to UNKNOWN. The failure email (counts only) is sent when the final status is FAILED, COMPLETED_WITH_ERRORS,
 * CONFLICT or UNKNOWN. The X-APIM-ID header comes from the External Credential; bodies are never logged.
 *
 * Transient problems (exception, HTTP 5xx, 408, 429, unreadable body) keep the polling going. Other 4xx answers
 * (for example 404 for an unknown run or 401 for a broken credential) will not fix themselves, so the run is marked
 * UNKNOWN at once.
 */
public with sharing class EmburseImportPoller implements Queueable, Database.AllowsCallouts {

    /** Delay between two polls, in minutes. */
    public static final Integer POLL_DELAY_MINUTES = 2;
    /** Used when the setting is blank or lower than 1. */
    public static final Integer DEFAULT_MAX_POLL_ATTEMPTS = 30;
    /** Callout timeout in milliseconds. */
    public static final Integer TIMEOUT_MS = 30000;

    private final Id runRecordId;
    private final Integer attempt;
    /** Gaps of the last report this poll read (CRTN-234/245 2026-12-04); used by finish() for the data-gap register. */
    private EmburseDataGapService.GapReport gapReport;

    /**
     * @param runRecordId Id of the Emburse_Import_Run__c to follow
     * @param attempt number of this poll, starting at 1
     */
    public EmburseImportPoller(Id runRecordId, Integer attempt) {
        this.runRecordId = runRecordId;
        this.attempt = attempt == null ? 1 : attempt;
    }

    /**
     * @param context queueable context (unused)
     */
    public void execute(QueueableContext context) {
        Emburse_Import_Run__c run = EmburseImportService.getRunForJob(runRecordId);
        if (run == null || String.isBlank(run.Run_Id__c) || EmburseImportService.isTerminal(run.Status__c)) {
            return;
        }
        EmburseImportService.Settings settings = EmburseImportService.getSettings();
        Integer maxAttempts = (settings.maxPollAttempts == null || settings.maxPollAttempts < 1)
            ? DEFAULT_MAX_POLL_ATTEMPTS : settings.maxPollAttempts;

        run.Poll_Attempts__c = attempt;
        String transientError = poll(run);

        if (transientError != null && transientError.startsWith('FATAL:')) {
            EmburseImportService.markFinal(
                run, EmburseImportService.STATUS_UNKNOWN, transientError.substringAfter('FATAL:').trim()
            );
            finish(run);
            return;
        }
        if (EmburseImportService.isTerminal(run.Status__c)) {
            finish(run);
            return;
        }
        if (attempt >= maxAttempts) {
            EmburseImportService.markFinal(
                run, EmburseImportService.STATUS_UNKNOWN,
                'The run status was not final after ' + attempt + ' polls.'
            );
            finish(run);
            return;
        }
        if (transientError != null) {
            run.Error_Text__c = transientError;
        }
        EmburseImportService.saveRun(run);
        if (System.isQueueable() && (Test.isRunningTest() || System.AsyncInfo.hasMaxStackDepth())) {
            // Developer and test contexts limit the chain depth; the next poll is not queued and the run stays RUNNING.
            return;
        }
        System.enqueueJob(new EmburseImportPoller(run.Id, attempt + 1), POLL_DELAY_MINUTES);
    }

    /**
     * One GET against Mule; applies the report to the Run in memory.
     * @return null when the report was applied; 'FATAL: ...' for an answer that will not fix itself; otherwise a
     *         short transient error text
     */
    private String poll(Emburse_Import_Run__c run) {
        HttpResponse response;
        try {
            response = new Http().send(buildRequest(run));
        } catch (System.CalloutException e) {
            return 'Poll failed (' + e.getTypeName() + '): ' + e.getMessage();
        } catch (Exception e) {
            return 'Poll failed (' + e.getTypeName() + '): ' + (e.getMessage() ?? '').left(500);
        }
        Integer code = response.getStatusCode();
        if (code == 200) {
            try {
                EmburseImportService.applyRunReport(run, response.getBody());
                gapReport = EmburseDataGapService.parse(response.getBody()); // CRTN-234/245 2026-12-04: data-gap register
                return null;
            } catch (EmburseImportException e) {
                return e.getMessage();
            }
        }
        Boolean clientError = code >= 400 && code < 500 && code != 408 && code != 429;
        return clientError
            ? 'FATAL: The import service answered the status check with HTTP ' + code + '.'
            : 'The import service answered the status check with HTTP ' + code + '.';
    }

    private static HttpRequest buildRequest(Emburse_Import_Run__c run) {
        HttpRequest request = new HttpRequest();
        request.setEndpoint(EmburseImportService.runEndpoint(run.Run_Id__c));
        request.setMethod('GET');
        request.setHeader('Accept', 'application/json');
        request.setHeader('x-correlation-id', run.Id);
        // No X-APIM-ID here: the External Credential adds it.
        request.setTimeout(TIMEOUT_MS);
        return request;
    }

    private void finish(Emburse_Import_Run__c run) {
        if (run.Finished_At__c == null) {
            run.Finished_At__c = System.now();
        }
        EmburseImportService.saveRun(run);
        EmburseImportService.notifyIfNeeded(run);
        syncDataGaps(run);
    }

    /**
     * CRTN-234/245 2026-12-04: updates the data-gap register from the final Mule report. Skipped when Mule sent no gaps (an older build) and when
     * the status was forced to UNKNOWN by this poller (the last report was not final). A problem with the register never changes the run result:
     * it is added to the error text of the run.
     */
    private void syncDataGaps(Emburse_Import_Run__c run) {
        if (gapReport == null || !gapReport.present || run.Status__c == EmburseImportService.STATUS_UNKNOWN) {
            return;
        }
        EmburseDataGapService.SyncResult result;
        try {
            result = EmburseDataGapService.sync(run.Id, gapReport, System.now());
        } catch (Exception e) {
            result = new EmburseDataGapService.SyncResult();
            result.errorText = 'The data gap register was not updated (' + e.getTypeName() + '): ' + (e.getMessage() ?? '').left(300);
        }
        String note = result.errorText;
        if (note == null && result.deferred > 0) {
            note = 'The data gap register is behind by ' + result.deferred + ' gaps (DML row limit); the next run adds them.';
        }
        if (note != null) {
            run.Error_Text__c = String.isBlank(run.Error_Text__c) ? note : (run.Error_Text__c + ' | ' + note).left(32768);
            EmburseImportService.saveRun(run);
        }
    }
}
