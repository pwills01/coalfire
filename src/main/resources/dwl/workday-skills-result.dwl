%dw 2.0
output application/java
fun written(r) = if (r == null) { attempted: 0, succeeded: 0, failed: 0, errors: [] } else do {
	var items = r.items default []
	var bad = items filter (not $.successful)
	---
	{
		attempted: sizeOf(items),
		succeeded: sizeOf(items) - sizeOf(bad),
		failed: sizeOf(bad),
		errors: bad map ((i) -> (i.errors[0].statusCode default "UNKNOWN") ++ ": " ++ (i.errors[0].message default ""))
	}
}
---
{
	runId: vars.wdRun.runId default vars.runId,
	batch: vars.wdRun.batch,
	dryRun: vars.wdRun.dryRun,
	updatesEnabled: vars.wdProps.allowUpdate,
	summary: vars.plan.summary,
	written: {
		creates: written(vars.createResult),
		updates: written(vars.updateResult)
	},
	updatePreview: vars.plan.updatePreview,
	exceptions: vars.plan.exceptions
}
