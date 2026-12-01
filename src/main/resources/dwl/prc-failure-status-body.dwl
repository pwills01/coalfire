%dw 2.0
output application/java
---
{
	syncStatus: "ERROR",
	lastSyncTime: now(),
	lastError: (vars.docResult.error.code default "ERROR") ++ ": " ++ (vars.docResult.error.message default "")
}
