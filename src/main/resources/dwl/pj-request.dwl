%dw 2.0
output application/java
var b = if (payload is Object) payload else {}
var ids = (b.projectIds default []) as Array
var bad = ids filter (not (($ default "") matches /^[a-zA-Z0-9]{15,18}$/))
var maxP = b.maxProjects default 25
---
if (not isEmpty(bad)) { invalid: "projectIds must be 15 or 18 character Salesforce Ids" }
else if ((not (maxP is Number)) or maxP < 1 or maxP > 100) { invalid: "maxProjects must be between 1 and 100" }
else {
	projectIds: ids,
	maxProjects: maxP,
	dryRun: if (b.dryRun == null) true else (b.dryRun as Boolean)
}
