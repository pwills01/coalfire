/**
 * Queueable that polls Mule for the run report: GET callout:Mule_Integration_API + Mule_Path__c + '/' + runId (CRTN-265/246).
 *
 * Each poll copies status and counts into the Run. When the report is final (COMPLETED or COMPLETED_WITH_ERRORS) the
 * per record results (`outcomes`, or `exceptions` for an older Mule build) are applied to the Items and to the sync
 * fields of the milestones. A run that is not final is polled again by this class itself, two minutes later, until
 * Max_Poll_Attempts__c; then the status is set to UNKNOWN. The failure email (counts only) and the automatic retry are
 * handled by EmburseProjectSyncService.finalizeRun. The X-APIM-ID header comes from the External Credential; bodies are
 * never logged.
 *
 * Transient problems (exception, HTTP 5xx, 408, 429, unreadable body, results that could not be applied) keep the
 * polling going. Other 4xx answers (for example 404 for an unknown run or 401 for a broken credential) will not fix
 * themselves, so the run is marked UNKNOWN at once.
 */
public with sharing class EmburseProjectSyncPoller implements Queueable, Database.AllowsCallouts {

    /** Delay between two polls, in minutes. */
    public static final Integer POLL_DELAY_MINUTES = 2;
    /** Used when the setting is blank or lower than 1. */
    public static final Integer DEFAULT_MAX_POLL_ATTEMPTS = 30;
    /** Callout timeout in milliseconds. */
    public static final Integer TIMEOUT_MS = 30000;

    private final Id runRecordId;
    private final Integer attempt;

    /**
     * @param runRecordId Id of the Emburse_Project_Sync_Run__c to follow
     * @param attempt number of this poll, starting at 1
     */
    public EmburseProjectSyncPoller(Id runRecordId, Integer attempt) {
        this.runRecordId = runRecordId;
        this.attempt = attempt == null ? 1 : attempt;
    }

    /**
     * @param context queueable context (unused)
     */
    public void execute(QueueableContext context) {
        Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.getRunForJob(runRecordId);
        if (run == null || String.isBlank(run.Run_Id__c) || EmburseProjectSyncService.isTerminal(run.Status__c)) {
            return;
        }
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncService.getSettings();
        Integer maxAttempts = (settings.maxPollAttempts == null || settings.maxPollAttempts < 1)
            ? DEFAULT_MAX_POLL_ATTEMPTS : settings.maxPollAttempts;

        run.Poll_Attempts__c = attempt;
        String transientError = poll(run);

        if (transientError != null && transientError.startsWith('FATAL:')) {
            EmburseProjectSyncService.markFinal(
                run, EmburseProjectSyncService.STATUS_UNKNOWN, transientError.substringAfter('FATAL:').trim()
            );
            EmburseProjectSyncService.finalizeRun(run);
            return;
        }
        if (EmburseProjectSyncService.isTerminal(run.Status__c)) {
            EmburseProjectSyncService.finalizeRun(run);
            return;
        }
        if (attempt >= maxAttempts) {
            EmburseProjectSyncService.markFinal(
                run, EmburseProjectSyncService.STATUS_UNKNOWN,
                'The run status was not final after ' + attempt + ' polls.'
            );
            EmburseProjectSyncService.finalizeRun(run);
            return;
        }
        if (transientError != null) {
            run.Error_Text__c = transientError;
        }
        EmburseProjectSyncService.saveRun(run);
        if (System.isQueueable() && (Test.isRunningTest() || System.AsyncInfo.hasMaxStackDepth())) {
            // Developer and test contexts limit the chain depth; the next poll is not queued and the run stays RUNNING.
            return;
        }
        System.enqueueJob(new EmburseProjectSyncPoller(run.Id, attempt + 1), POLL_DELAY_MINUTES);
    }

    /**
     * One GET against Mule; applies the report to the Run in memory and, for a final report, the per record results.
     * @return null when the report was applied; 'FATAL: ...' for an answer that will not fix itself; otherwise a
     *         short transient error text
     */
    private static String poll(Emburse_Project_Sync_Run__c run) {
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
            return applyReport(run, response.getBody());
        }
        Boolean clientError = code >= 400 && code < 500 && code != 408 && code != 429;
        return clientError
            ? 'FATAL: The sync service answered the status check with HTTP ' + code + '.'
            : 'The sync service answered the status check with HTTP ' + code + '.';
    }

    private static String applyReport(Emburse_Project_Sync_Run__c run, String body) {
        Map<String, Object> report;
        try {
            report = EmburseProjectSyncService.parseReport(body);
            EmburseProjectSyncService.applyRunReport(run, report);
        } catch (EmburseProjectSyncException e) {
            return e.getMessage();
        }
        Boolean finishedWithResults = run.Status__c == EmburseProjectSyncService.STATUS_COMPLETED
            || run.Status__c == EmburseProjectSyncService.STATUS_COMPLETED_WITH_ERRORS;
        if (!finishedWithResults) {
            return null;
        }
        try {
            EmburseProjectSyncService.applyOutcomes(
                run, EmburseProjectSyncService.parseOutcomes(report), EmburseProjectSyncService.hasOutcomes(report)
            );
        } catch (Exception e) {
            // Keep the run open so that the next poll applies the results again (applying is repeatable).
            run.Status__c = EmburseProjectSyncService.STATUS_RUNNING;
            return 'The results could not be applied (' + e.getTypeName() + ').';
        }
        return null;
    }

    private static HttpRequest buildRequest(Emburse_Project_Sync_Run__c run) {
        HttpRequest request = new HttpRequest();
        request.setEndpoint(EmburseProjectSyncService.runEndpoint(run.Run_Id__c));
        request.setMethod('GET');
        request.setHeader('Accept', 'application/json');
        request.setHeader('x-correlation-id', run.Id);
        // No X-APIM-ID here: the External Credential adds it.
        request.setTimeout(TIMEOUT_MS);
        return request;
    }
}
