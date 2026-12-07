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
	// SPP language level (1 Beginner, 2 Intermediate, 3 Expert (Fluent), 4 Native) -> Certinia rating.
	// Same-number map chosen 2026-12-04; practice leads to confirm. Unmapped levels go to the exception report.
	languageRatingMap: {
		"1": Mule::p('workday.skills.language.l1'),
		"2": Mule::p('workday.skills.language.l2'),
		"3": Mule::p('workday.skills.language.l3'),
		"4": Mule::p('workday.skills.language.l4')
	} filterObject ($ != null and $ != ""),
	approvalStatus: Mule::p('workday.skills.approvalStatus'),
	allowUpdate: Mule::p('workday.skills.allowUpdate') == "true"
}
