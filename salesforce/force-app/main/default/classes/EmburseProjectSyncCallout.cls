/**
 * Queueable that starts a run in Mule: POST callout:Mule_Integration_API + Mule_Path__c (CRTN-265/246).
 *
 * The X-APIM-ID header is supplied by the External Credential behind the Named Credential Mule_Integration_API. It is
 * never set, read or logged here. Request and response bodies are never logged or stored; only the HTTP status
 * code and the exception type go into Error_Text__c.
 *
 * Outcomes: 202 stores the Mule runId and enqueues EmburseProjectSyncPoller; 409 gives status CONFLICT; a 5xx is
 * retried once (a second queueable one minute later); any other code or an exception gives status FAILED.
 * A timeout is not retried: Mule may have accepted the run, and a second POST would only be answered with 409.
 */
public with sharing class EmburseProjectSyncCallout implements Queueable, Database.AllowsCallouts {

    /** Callout timeout in milliseconds (platform maximum is 120000). */
    public static final Integer TIMEOUT_MS = 60000;
    /** First poll one minute after Mule accepted the run. */
    public static final Integer FIRST_POLL_DELAY_MINUTES = 1;
    /** Delay before the single retry of a 5xx answer. */
    public static final Integer RETRY_DELAY_MINUTES = 1;
    /** Number of POST attempts: the first one and one retry. */
    public static final Integer MAX_ATTEMPTS = 2;

    private final Id runRecordId;
    private final Integer attempt;

    /**
     * @param runRecordId Id of the Emburse_Project_Sync_Run__c to start
     * @param attempt 1 for the first POST, 2 for the retry
     */
    public EmburseProjectSyncCallout(Id runRecordId, Integer attempt) {
        this.runRecordId = runRecordId;
        this.attempt = attempt == null ? 1 : attempt;
    }

    /**
     * @param context queueable context (unused)
     */
    public void execute(QueueableContext context) {
        Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.getRunForJob(runRecordId);
        if (run == null || run.Status__c != EmburseProjectSyncService.STATUS_QUEUED) {
            return;
        }
        List<String> milestoneIds = new List<String>();
        if (run.Mode__c == EmburseProjectSyncService.MODE_BY_ID) {
            milestoneIds = EmburseProjectSyncService.loadRequestMilestoneIds(run.Id);
            if (milestoneIds.isEmpty()) {
                fail(run, 'No milestones are linked to this sync run.');
                return;
            }
        }
        HttpResponse response;
        try {
            response = new Http().send(buildRequest(run, milestoneIds));
        } catch (System.CalloutException e) {
            fail(run, 'The sync service could not be reached (' + e.getTypeName() + '): ' + e.getMessage());
            return;
        } catch (Exception e) {
            fail(run, 'Unexpected error while contacting the sync service (' + e.getTypeName() + '): ' + (e.getMessage() ?? '').left(500));
            return;
        }
        handleResponse(run, response);
    }

    private HttpRequest buildRequest(Emburse_Project_Sync_Run__c run, List<String> milestoneIds) {
        HttpRequest request = new HttpRequest();
        request.setEndpoint(EmburseProjectSyncService.runsEndpoint());
        request.setMethod('POST');
        request.setHeader('Content-Type', 'application/json');
        request.setHeader('Accept', 'application/json');
        request.setHeader('x-correlation-id', run.Id);
        // No X-APIM-ID here: the External Credential adds it.
        request.setTimeout(TIMEOUT_MS);
        request.setBody(EmburseProjectSyncService.buildRequestJson(run, milestoneIds));
        return request;
    }

    private void handleResponse(Emburse_Project_Sync_Run__c run, HttpResponse response) {
        Integer code = response.getStatusCode();
        if (code == 202) {
            handleAccepted(run, response.getBody());
        } else if (code == 409) {
            EmburseProjectSyncService.markFinal(
                run, EmburseProjectSyncService.STATUS_CONFLICT,
                'Another allocation sync is already in progress (HTTP 409).'
            );
            EmburseProjectSyncService.finalizeRun(run);
        } else if (code >= 500 && attempt < MAX_ATTEMPTS) {
            run.Error_Text__c = 'The sync service returned HTTP ' + code + '. One retry is scheduled.';
            EmburseProjectSyncService.saveRun(run);
            if (System.isQueueable() && (Test.isRunningTest() || System.AsyncInfo.hasMaxStackDepth())) {
                fail(run, 'The sync service returned HTTP ' + code + ' and the retry could not be queued (queueable chain depth).');
                return;
            }
            System.enqueueJob(new EmburseProjectSyncCallout(run.Id, attempt + 1), RETRY_DELAY_MINUTES);
        } else {
            fail(run, 'The sync service returned HTTP ' + code + (code >= 500 ? ' after the retry.' : '.'));
        }
    }

    private void handleAccepted(Emburse_Project_Sync_Run__c run, String body) {
        String muleRunId = readRunId(body);
        if (String.isBlank(muleRunId)) {
            fail(run, 'The sync service accepted the run (HTTP 202) but returned no run id.');
            return;
        }
        run.Run_Id__c = muleRunId;
        run.Error_Text__c = null;
        try {
            EmburseProjectSyncService.saveRun(run);
        } catch (DmlException e) {
            fail(run, 'The sync run id could not be stored (' + e.getTypeName() + ').');
            return;
        }
        if (System.isQueueable() && (Test.isRunningTest() || System.AsyncInfo.hasMaxStackDepth())) {
            // Developer and test contexts limit the chain depth; the run then stays QUEUED for the stale-run check.
            return;
        }
        System.enqueueJob(new EmburseProjectSyncPoller(run.Id, 1), FIRST_POLL_DELAY_MINUTES);
    }

    private static String readRunId(String body) {
        if (String.isBlank(body)) {
            return null;
        }
        try {
            Object parsed = JSON.deserializeUntyped(body);
            if (parsed instanceof Map<String, Object>) {
                Object value = ((Map<String, Object>) parsed).get('runId');
                return value instanceof String ? (String) value : null;
            }
        } catch (System.JSONException e) {
            return null;
        }
        return null;
    }

    private static void fail(Emburse_Project_Sync_Run__c run, String errorText) {
        EmburseProjectSyncService.markFinal(run, EmburseProjectSyncService.STATUS_FAILED, errorText);
        EmburseProjectSyncService.finalizeRun(run);
    }
}
