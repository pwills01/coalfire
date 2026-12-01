%dw 2.0
output application/x-www-form-urlencoded
---
{
	grant_type: "client_credentials",
	client_assertion_type: "urn:ietf:params:oauth:client-assertion-type:jwt-bearer",
	client_assertion: vars.nsAssertion
}
