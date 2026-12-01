%dw 2.0
import modules::ErrorMap
output application/java
var b = ErrorMap::body(error, vars.correlationId)
---
{
	projectId: vars.pj.id,
	projectName: vars.pj.name,
	stage: vars.pj.stage,
	action: "REJECTED",
	dryRun: vars.pjReq.dryRun,
	error: {
		code: vars.rejectCode default b.code,
		message: b.message,
		retryable: b.retryable
	}
}
