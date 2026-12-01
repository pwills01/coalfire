%dw 2.0
output application/java
var maxId = vars.plan.summary.maxNetsuiteRateId
var failures = (vars.upsertItems default []) filter ((i) -> not i.successful)
var override = (vars.fxRun.sinceId != null) or (vars.fxRun.sinceDate != null)
var move = (not vars.fxRun.dryRun) and (not override) and isEmpty(failures) and (maxId != null)
---
{
	moved: move,
	value: if (move) (maxId as String) else vars.fxWatermark
}
