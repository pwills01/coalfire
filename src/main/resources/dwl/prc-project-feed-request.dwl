%dw 2.0
import modules::AllocationMap
output application/java
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * Validates POST /prc-project-feed/api/v1/feed-runs (vars.runReq). dryRun defaults to allocationSync.dryRun (true).
 * Result: { dryRun, mode, projectIds, milestoneIds, trigger, requestedBy, invalid }, invalid = null or a message.
 * The rules live in modules/AllocationMap.dwl (validateRequest) so they are unit tested.
 */
---
AllocationMap::validateRequest(payload, p('allocationSync.dryRun') as Boolean)
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed
