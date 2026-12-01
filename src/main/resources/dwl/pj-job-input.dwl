%dw 2.0
import modules::ProjectModel
output application/java
var p = vars.pj
---
{
	externalId: p.id,
	name: ProjectModel::jobName(p),
	customerNetsuiteId: vars.customer.netsuiteCustomerId,
	subsidiary: vars.subsidiaryId,
	currency: p.currency,
	startDate: p.startDate,
	endDate: p.endDate,
	statusId: ProjectModel::statusId(p.stage, vars.netsuiteProps.jobStatus),
	legacyId: p.legacyProjectId,
	customerPo: p.customerPo
}
