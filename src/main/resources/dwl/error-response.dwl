%dw 2.0
import modules::ErrorMap
output application/json
---
ErrorMap::body(error, vars.correlationId default null)
