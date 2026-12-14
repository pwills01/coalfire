%dw 2.0
output application/java
import modules::LineWarnings
import modules::CertiniaModel
var warnings = LineWarnings::forDocument(vars.doc)
---
{
	certiniaId: vars.doc.id,
	documentNumber: vars.doc.documentNumber,
	documentType: vars.doc.documentType,
	outcome: "SKIPPED",
	totals: { certinia: vars.doc.netAmount },
	(warnings: warnings) if (not isEmpty(warnings)),
	(error: { code: "LOCKED", message: "Another run is processing this document", retryable: true }) if (vars.skipReason == "LOCKED"),
	(syncStatus: "PENDING") if (vars.skipReason == "DRY_RUN"),
	// dry run only: which project the header would carry (scope SINGLE, MULTIPLE = blank, HEADER, NONE) and whether it is sent (netsuite.project.header)
	(headerProject: {
		scope: vars.doc.projectScope,
		projectId: vars.doc.project.id,
		projectName: vars.doc.project.name,
		netsuiteProjectId: vars.doc.project.netsuiteId,
		willSend: (Mule::p('netsuite.project.header') == "true") and (vars.doc.project.netsuiteId != null)
	}) if (vars.skipReason == "DRY_RUN"),
	// dry run only: the ship-to each line would send (null address = line addresses are not read)
	(shipTo: (vars.doc.lines default []) filter ($.shipToAddress != null) map {
		lineId: $.id,
		lineNumber: $.lineNumber,
		address: $.shipToAddress,
		willSend: CertiniaModel::shipToComplete($.shipToAddress)
	}) if (vars.skipReason == "DRY_RUN")
}
