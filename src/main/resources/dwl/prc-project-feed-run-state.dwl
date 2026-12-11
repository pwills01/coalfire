%dw 2.0
import modules::AllocationOutcomes
output application/java
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * Run report saved in Run_State_Store under the runId (read back by GET .../feed-runs/{runId}).
 * Same script for the QUEUED, RUNNING, final and FAILED saves.
 */
---
AllocationOutcomes::runState(
	vars.runId,
	vars.runStatus,
	vars.runReq,
	vars.feedCfg default { granularity: p('allocationSync.granularity') },
	vars.writeActive default false,
	vars.startedAt,
	vars.finishedAt,
	vars.outcomes default [],
	vars.runError,
	p('allocationSync.reportOutcomesMax') as Number,
	vars.personReport default null
)
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed
