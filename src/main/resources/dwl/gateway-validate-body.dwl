%dw 2.0
import try from dw::Runtime
/**
 * Replaces the request checks APIkit did on a POST: content type, JSON syntax, required fields, unknown fields.
 * Returns null when the request is fine, otherwise { type: "BAD_REQUEST" | "UNSUPPORTED_MEDIA_TYPE", message }.
 * Field-level rules beyond this stay in the sub-flows (prc-*-request.dwl), as before.
 */
output application/java
var spec = vars.routeLookup.route
var contentType = (attributes.headers."content-type" default "") as String
var hasBody = ((attributes.headers."content-length" default "0") as Number) > 0 or attributes.headers."transfer-encoding" != null
fun fail(t: String, m: String) = { "type": t, message: m }
---
if (spec.body == null) null
else if (not hasBody)
	(if (spec.body == "required") fail("BAD_REQUEST", "A JSON request body is required") else null)
else if (not (lower(contentType) startsWith "application/json"))
	fail("UNSUPPORTED_MEDIA_TYPE", "Content-Type must be application/json")
else do {
	var checked = try(() -> do {
		var isObj = payload is Object
		var names = if (isObj) (namesOf(payload) map ($ as String)) else []
		---
		{
			isObj: isObj,
			missing: (spec.required default []) filter (k) -> ((not (names contains k)) or payload[k] == null),
			unknown: if (spec.allowed != null) (names filter (n) -> not (spec.allowed contains n)) else []
		}
	})
	---
	if (not checked.success) fail("BAD_REQUEST", "The request body is not valid JSON")
	else if (not checked.result.isObj) fail("BAD_REQUEST", "The request body must be a JSON object")
	else if (not isEmpty(checked.result.missing)) fail("BAD_REQUEST", "Missing required field(s): " ++ (checked.result.missing joinBy ", "))
	else if (not isEmpty(checked.result.unknown)) fail("BAD_REQUEST", "Unknown field(s): " ++ (checked.result.unknown joinBy ", "))
	else null
}
