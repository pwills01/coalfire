%dw 2.0
output application/java
import modules::LineWarnings
var warnings = LineWarnings::forDocument(vars.doc)
---
{
	certiniaId: vars.doc.id,
	documentNumber: vars.doc.documentNumber,
	documentType: vars.doc.documentType,
	outcome: if (vars.created) "CREATED" else "UPDATED",
	syncStatus: if (vars.match) "ACKNOWLEDGED" else "ERROR",
	netsuiteId: vars.nsDoc.netsuiteId,
	netsuiteNumber: vars.nsDoc.tranId,
	taxReturned: true,
	(warnings: warnings) if (not isEmpty(warnings)),
	totals: {
		certinia: vars.doc.netAmount,
		netsuite: vars.nsDoc.netTotal,
		certiniaTax: vars.certiniaAfter.taxAmount,
		netsuiteTax: vars.nsDoc.taxTotal,
		certiniaTotal: vars.certiniaAfter.totalAmount,
		netsuiteTotal: vars.nsDoc.total,
		match: vars.match
	}
}
