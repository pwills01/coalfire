%dw 2.0
/**
 * Maps Mule error types to the API Error schema (code, message, retryable) and HTTP status.
 * APP:NOT_FOUND, METHOD_NOT_ALLOWED, UNSUPPORTED_MEDIA_TYPE and BAD_REQUEST also come from the gateway routing (modules/RouteTable.dwl).
 * The APIKIT:* rows are kept for completeness; the app no longer uses the apikit:router.
 * APP:* types are raised by our own flows (raise-error) or by error-mapping on NetSuite calls.
 */
var table = {
	"APIKIT:BAD_REQUEST":            { status: 400, code: "BAD_REQUEST",            retryable: false },
	"APIKIT:NOT_FOUND":              { status: 404, code: "NOT_FOUND",              retryable: false },
	"APIKIT:METHOD_NOT_ALLOWED":     { status: 405, code: "METHOD_NOT_ALLOWED",     retryable: false },
	"APIKIT:NOT_ACCEPTABLE":         { status: 406, code: "NOT_ACCEPTABLE",         retryable: false },
	"APIKIT:UNSUPPORTED_MEDIA_TYPE": { status: 415, code: "UNSUPPORTED_MEDIA_TYPE", retryable: false },
	"APIKIT:NOT_IMPLEMENTED":        { status: 501, code: "NOT_IMPLEMENTED",        retryable: false },
	"APP:UNAUTHORIZED":    { status: 401, code: "UNAUTHORIZED",         retryable: false },
	"APP:BAD_REQUEST":     { status: 400, code: "BAD_REQUEST",          retryable: false },
	"APP:NOT_FOUND":       { status: 404, code: "NOT_FOUND",            retryable: false },
	"APP:METHOD_NOT_ALLOWED":     { status: 405, code: "METHOD_NOT_ALLOWED",     retryable: false },
	"APP:UNSUPPORTED_MEDIA_TYPE": { status: 415, code: "UNSUPPORTED_MEDIA_TYPE", retryable: false },
	"APP:CONFLICT":        { status: 409, code: "CONFLICT",             retryable: false },
	"APP:NS_REJECTED":     { status: 422, code: "NETSUITE_REJECTED",    retryable: false },
	"APP:MISSING_ITEM_MAPPING": { status: 422, code: "MISSING_ITEM_MAPPING", retryable: false },
	"APP:MISSING_PROJECT_MAPPING": { status: 422, code: "MISSING_PROJECT_MAPPING", retryable: false },
	"APP:AMBIGUOUS_PROJECT_MAPPING": { status: 422, code: "AMBIGUOUS_PROJECT_MAPPING", retryable: false },
	"APP:PROJECT_INCOMPLETE": { status: 422, code: "PROJECT_INCOMPLETE", retryable: false },
	"APP:CUSTOMER_INCOMPLETE": { status: 422, code: "CUSTOMER_INCOMPLETE", retryable: false },
	"APP:CUSTOMER_NAME_CONFLICT": { status: 422, code: "CUSTOMER_NAME_CONFLICT", retryable: false },
	"APP:ITEM_SUBSIDIARY_MISMATCH": { status: 422, code: "ITEM_SUBSIDIARY_MISMATCH", retryable: false },
	"APP:TOO_MANY_CANDIDATES": { status: 422, code: "TOO_MANY_CANDIDATES", retryable: false },
	"APP:TAX_RESULT_INVALID": { status: 422, code: "TAX_RESULT_INVALID", retryable: false },
	"APP:NS_UNAVAILABLE":  { status: 503, code: "NETSUITE_UNAVAILABLE", retryable: true },
	"APP:NS_AUTH":         { status: 500, code: "NETSUITE_AUTH_FAILED", retryable: false },
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
	"APP:EMBURSE_REJECTED":     { status: 422, code: "EMBURSE_REJECTED",     retryable: false },
	"APP:EMBURSE_UNAVAILABLE":  { status: 503, code: "EMBURSE_UNAVAILABLE",  retryable: true },
	"APP:EMBURSE_RATE_LIMITED": { status: 503, code: "EMBURSE_RATE_LIMITED", retryable: true },
	"APP:EMBURSE_AUTH":         { status: 500, code: "EMBURSE_AUTH_FAILED",  retryable: false },
	"APP:WRITE_NOT_ALLOWED":    { status: 403, code: "WRITE_NOT_ALLOWED",    retryable: false },
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
	"SALESFORCE:CONNECTIVITY": { status: 503, code: "CERTINIA_UNAVAILABLE", retryable: true },
	"SALESFORCE:TIMEOUT":      { status: 503, code: "CERTINIA_UNAVAILABLE", retryable: true },
	"SALESFORCE:UNAVAILABLE":  { status: 503, code: "CERTINIA_UNAVAILABLE", retryable: true }
}

fun key(e) = (e.errorType.namespace default "MULE") ++ ":" ++ (e.errorType.identifier default "ANY")
fun entry(e) = table[key(e)] default { status: 500, code: "INTERNAL_ERROR", retryable: false }
fun status(e) = entry(e).status
// Only our own APP:* messages and APIkit validation messages are written for people. Anything else (DataWeave script errors,
// connector exceptions) can contain code or internals, so the caller gets a generic text and the detail stays in the log
// under the correlation id.
fun message(e, correlationId) =
	if (["APP", "APIKIT"] contains (e.errorType.namespace default "MULE")) (e.description default "Unexpected error")
	else if (entry(e).retryable) "A connected system is temporarily unavailable. Try again shortly."
	else "An unexpected error occurred. Please contact support" ++ (if (correlationId != null) " and quote reference " ++ correlationId else "") ++ "."
fun body(e, correlationId) = {
	code: entry(e).code,
	message: message(e, correlationId),
	retryable: entry(e).retryable,
	correlationId: correlationId
}
