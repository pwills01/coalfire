%dw 2.0
output application/java
---
{
	netsuiteCustomerId: payload.id,
	name: payload.companyName default payload.entityId,
	subsidiaryId: payload.subsidiary.id
}
