/**
 * Background job of the change-driven sync (CRTN-265/246). Queued by EmburseEventSyncService with the ids collected by a
 * trigger; resolves them to revenue milestones and starts one BY_ID run with trigger EVENT.
 *
 * Ends quietly when the kill switch was turned off meanwhile or when nothing resolves. While another run is active the
 * job queues itself again after a short delay (MAX_ATTEMPTS tries in all); only when the run is still active after the last
 * try is the change left to the daily full run. Any other error is not caught: the platform records it on the job.
 *
 * Callouts are not made here: EmburseProjectSyncService.startByMilestones queues EmburseProjectSyncCallout, as for a manual sync.
 */
public with sharing class EmburseEventSyncQueueable implements Queueable {

    /** How many times the job tries to start its run while another run is active. */
    public static final Integer MAX_ATTEMPTS = 4;
    /** Minutes the job waits before it tries again while another run is active. */
    public static final Integer RETRY_DELAY_MINUTES = 2;

    private final EmburseEventSyncService.EventSet events;
    private final Integer attempt;

    /**
     * @param events the ids collected by the trigger
     */
    public EmburseEventSyncQueueable(EmburseEventSyncService.EventSet events) {
        this(events, 1);
    }

    /**
     * @param events the ids collected by the trigger
     * @param attempt number of this try, starting at 1
     */
    public EmburseEventSyncQueueable(EmburseEventSyncService.EventSet events, Integer attempt) {
        this.events = events;
        this.attempt = attempt == null ? 1 : attempt;
    }

    /**
     * @param context queueable context (unused)
     */
    public void execute(QueueableContext context) {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncService.getSettings();
        if (settings.eventSyncEnabled != true) {
            return;
        }
        Integer maxCount = EmburseProjectSyncService.clampMaxMilestones(settings.maxMilestonesPerRun);
        Set<Id> resolved = EmburseEventSyncService.resolveMilestoneIds(events, settings.revenueMilestoneSuffix, maxCount + 1);
        List<Id> milestoneIds = EmburseEventSyncService.limitIds(resolved, maxCount);
        if (milestoneIds.isEmpty()) {
            return;
        }
        if (resolved.size() > maxCount) {
            System.debug(LoggingLevel.WARN, 'Emburse event sync: ' + (resolved.size() - maxCount) + ' milestone(s) over the run maximum are left for the daily run.');
        }
        try {
            EmburseProjectSyncService.startByMilestones(
                milestoneIds, settings.defaultDryRun, EmburseProjectSyncService.TRIGGER_EVENT, null, null, null
            );
        } catch (EmburseProjectSyncException e) {
            // A run is active: wait and try again, so that a second change made while the first run is still going is not lost.
            // Any other cause (a milestone deleted meanwhile): nothing to do, the daily full run covers it.
            if (e.getMessage() == EmburseProjectSyncService.ACTIVE_RUN_MESSAGE && attempt < MAX_ATTEMPTS) {
                AsyncOptions options = new AsyncOptions();
                options.MinimumQueueableDelayInMinutes = RETRY_DELAY_MINUTES;
                try {
                    System.enqueueJob(new EmburseEventSyncQueueable(events, attempt + 1), options);
                } catch (AsyncException asyncError) {
                    // The platform refused another queued job (chain depth or queue limit): the daily full run covers the change.
                    System.debug(LoggingLevel.WARN, 'Emburse event sync: the job could not be queued again: ' + asyncError.getMessage());
                }
            }
            return;
        }
    }
}
