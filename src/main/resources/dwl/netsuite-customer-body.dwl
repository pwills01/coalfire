%dw 2.0
import modules::CustomerModel
output application/json skipNullOn="everywhere"
---
CustomerModel::toNetSuite(vars.customerIn, vars.netsuiteProps)
