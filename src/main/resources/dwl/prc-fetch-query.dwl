%dw 2.0
output application/java
var ids = vars.runReq.documentIds
---
if (not isEmpty(ids))
	{ ids: ids joinBy ",", limit: sizeOf(ids) as String }
else
	{ approved: "true", syncStatus: "NOT_ACKNOWLEDGED", limit: vars.runReq.maxDocuments as String }
