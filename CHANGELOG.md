# Changelog

## 1.0.0

First MyTraceLight release.

- Traces are propagated with the `mytracelight-trace` header and `mytracelight-*` baggage members. W3C `traceparent` is supported as well.
- Requests to the server use the `X-MyTraceLight-Auth` header.
- Attributes set by the SDK use the `mytracelight.` prefix, for example `mytracelight.release`.
