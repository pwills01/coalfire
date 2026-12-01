%dw 2.0
import modules::ErrorMap
output application/java
---
ErrorMap::status(error)
