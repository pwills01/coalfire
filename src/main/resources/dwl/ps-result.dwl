%dw 2.0
output application/java
var plan = vars.psPlan
var items = vars.psUpdateItems default []
var records = plan.records
var failed = (records map ((r, i) -> { record: r, item: items[i] })) filter ((x) -> (x.item != null) and (not x.item.successful))
var attempted = sizeOf(items)
---
{
	runId: vars.runId,
	trigger: vars.psRun.trigger,
	dryRun: vars.psRun.dryRun,
	mode: vars.psRun.mode,
	startedAt: vars.psStartedAt,
	finishedAt: now() as String { format: "yyyy-MM-dd'T'HH:mm:ss'Z'" },
	summary: plan.summary,
	written: {
		attempted: attempted,
		succeeded: attempted - sizeOf(failed),
		failed: sizeOf(failed),
		errors: failed map ((x) -> {
			id: x.record.Id,
			code: x.item.errors[0].statusCode default "UNKNOWN",
			message: x.item.errors[0].message default (x.item.message default "Update failed")
		})
	},
	invoices: plan.changes filter ($$ < 200),
	invoicesTruncated: sizeOf(plan.changes) > 200
}
