%dw 2.0
output application/java
---
{
	projectId: vars.pj.id,
	projectName: vars.pj.name,
	stage: vars.pj.stage,
	action: vars.pjAction,
	dryRun: vars.pjReq.dryRun,
	(netsuiteProjectId: vars.pjNsId) if (vars.pjNsId != null),
	(customerNetsuiteId: vars.customer.netsuiteCustomerId) if (vars.customer != null),
	(customerAction: vars.customerAction) if (vars.customerAction != null),
	(customerBody: vars.customerBody) if (vars.pjReq.dryRun and vars.customerBody != null),
	(subsidiary: vars.subsidiaryId) if (vars.subsidiaryId != null),
	(body: vars.jobBody) if (vars.pjReq.dryRun and vars.jobBody != null),
	(error: { code: "WRITEBACK_FAILED", message: "The NetSuite project " ++ (vars.pjNsId default "") ++ " exists but its id could not be written to Certinia (" ++ (vars.pjWritebackError default "") ++ "). Run again: the project is linked, not created twice.", retryable: true }) if (vars.pjWritebackError != null)
}
