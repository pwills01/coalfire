/**
 * Background job of the change-driven sync (CRTN-265/246). Queued by EmburseEventSyncService with the ids collected by a
 * trigger; resolves them to revenue milestones and starts one BY_ID run with trigger EVENT.
 *
 * Ends quietly (the daily full run picks the change up) when the kill switch was turned off meanwhile, when nothing
 * resolves, or when a run is already active. Any other error is not caught: the platform records it on the job.
 *
 * Callouts are not made here: EmburseProjectSyncService.startByMilestones queues EmburseProjectSyncCallout, as for a manual sync.
 */
public with sharing class EmburseEventSyncQueueable implements Queueable {

    private final EmburseEventSyncService.EventSet events;

    /**
     * @param events the ids collected by the trigger
     */
    public EmburseEventSyncQueueable(EmburseEventSyncService.EventSet events) {
        this.events = events;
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
            // A run is active (or a milestone was deleted meanwhile): nothing to do, the daily full run covers it.
            return;
        }
    }
}
