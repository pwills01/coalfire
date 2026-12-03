%dw 2.0
import modules::RouteTable
output application/java
---
RouteTable::resolve(vars.apiName, attributes.method, attributes.requestPath)
