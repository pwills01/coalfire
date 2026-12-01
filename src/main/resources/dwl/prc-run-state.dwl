%dw 2.0
output application/java
var r = vars.results default []
fun n(o) = sizeOf(r filter $.outcome == o)
---
{
	runId: vars.runId,
	status: vars.runStatus,
	trigger: vars.runReq.trigger,
	dryRun: vars.runReq.dryRun,
	startedAt: vars.startedAt,
	finishedAt: vars.finishedAt,
	counts: {
		received: sizeOf(vars.documents default []),
		created: n("CREATED"),
		updated: n("UPDATED"),
		rejected: n("REJECTED"),
		totalsMismatch: sizeOf(r filter ($.totals.match == false))
	},
	results: r,
	(error: vars.runError) if (vars.runError != null)
}
