%dw 2.0
import modules::ExpenseImport
output application/java
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Run report saved in Run_State_Store under the runId (read back by GET .../expense-imports/{runId}).
 * Built from the run variables, so the same script is used for QUEUED, RUNNING, final and FAILED saves.
 */
---
ExpenseImport::runState(
	vars.runId,
	vars.runStatus,
	vars.runReq.dryRun,
	vars.runReq.lookbackDays,
	vars.startedAt,
	vars.finishedAt,
	vars.outcomes default [],
	vars.daysScanned default 0,
	vars.truncatedDays default [],
	vars.runError,
	vars.runReq, // CRTN-234/245 2026-11-24: request echo (trigger, reportIds, employeeIds, projectKeys)
	vars.failedDays default [], // CRTN-234/245 2026-11-27: days Emburse did not answer for
	vars.gapCleared default [] // CRTN-234/245 2026-12-04: gap keys whose lookup worked (data-gap register)
)
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
