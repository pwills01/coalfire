%dw 2.0
import modules::ErrorMap
output application/java
var b = ErrorMap::body(error, vars.correlationId)
---
{
	certiniaId: vars.doc.id,
	documentNumber: vars.doc.documentNumber,
	documentType: vars.doc.documentType,
	outcome: "REJECTED",
	syncStatus: "ERROR",
	totals: { certinia: vars.doc.netAmount },
	error: {
		code: vars.rejectCode default b.code,
		message: b.message,
		retryable: b.retryable
	}
}
