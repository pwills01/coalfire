%dw 2.0
output application/java
var plan = vars.plan
var items = vars.upsertItems default []
var failed = (plan.records map ((r, i) -> { record: r, item: items[i] })) filter ((x) -> (x.item != null) and (not x.item.successful))
var attempted = sizeOf(items)
---
{
	runId: vars.runId,
	trigger: vars.fxRun.trigger,
	dryRun: vars.fxRun.dryRun,
	startedAt: vars.fxStartedAt,
	finishedAt: now() as String { format: "yyyy-MM-dd'T'HH:mm:ss'Z'" },
	summary: plan.summary,
	written: {
		attempted: attempted,
		succeeded: attempted - sizeOf(failed),
		failed: sizeOf(failed),
		errors: failed map ((x) -> {
			externalId: x.record[vars.fxProps.externalIdField],
			code: x.item.errors[0].statusCode default "UNKNOWN",
			message: x.item.errors[0].message default (x.item.message default (write(x.item, "application/json") as String))
		})
	},
	watermark: {
		previous: vars.fxWatermark,
		current: vars.fxWatermarkNew,
		moved: vars.fxWatermarkMoved
	},
	accountingCurrenciesSeen: vars.fxTargets.seen,
	targets: vars.fxTargets.targets map ((t) -> { companyName: t.companyName, home: t.homeCode, currency: t.currencyCode }),
	missingAccountingCurrencies: vars.fxTargets.missing,
	changes: plan.changes filter ($$ < 200),
	changesTruncated: sizeOf(plan.changes) > 200,
	rejected: plan.rejected
}
