%dw 2.0
output application/java
---
{
	// Workday rating (2-5) -> Certinia pse__Rating__c picklist label.
	// Same-number map, proposed and pending practice-lead confirmation (open item 8).
	// Unmapped ratings go to the exception report.
	ratingMap: {
		"2": Mule::p('workday.skills.rating.w2'),
		"3": Mule::p('workday.skills.rating.w3'),
		"4": Mule::p('workday.skills.rating.w4'),
		"5": Mule::p('workday.skills.rating.w5')
	} filterObject ($ != null and $ != ""),
	approvalStatus: Mule::p('workday.skills.approvalStatus'),
	allowUpdate: Mule::p('workday.skills.allowUpdate') == "true"
}
