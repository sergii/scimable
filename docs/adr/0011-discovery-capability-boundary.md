# ADR 0011: Discovery must not overstate protocol capabilities

Status: Accepted for the experiment

Expose only resources implemented by the experiment. Do not mount default discovery routes that might advertise Groups, schema extensions or general operations not implemented here. Keep capability declarations explicit and covered by HTTP assertions. The limited PATCH and equality filter remain experimental with general capability flags disabled. Do not treat a green discovery suite as full protocol compliance.

Discovery requires an authenticated synthetic credential and returns identical non-sensitive metadata for every authorized fixture directory. Production authentication, tenant-dependent schema selection, full attribute support, and discovery configuration must be evaluated before releasing an adapter.

## Batch 2 update

Rack::Capabilities now computes static mounted resource and bounded equality-filter metadata from actual endpoint configuration, and supplies ServiceProviderConfig flags. No automatic flag promotion from protocol implementation, schema metadata, a reference adapter, or a green expected-results CI gate. The protocol coverage matrix tracks implementation, observed test evidence and HTTP advertisement separately. Any future generic HTTP capability must have explicit storage and authorization contracts, negative tests, installed-gem and independent interoperability evidence. Existing conservative flags remain unchanged.

## R6.1 mounted diagnostics

`Application#capabilities.feature_status` separates bounded implementation, per-resource enabled adapters, actual Bulk mounting, and general ServiceProviderConfig advertisement. It is trusted host diagnostic metadata, not a new wire extension or a claim that the adapter passed conformance. Verification is explicitly not attested by runtime configuration. The evidence ledger records CI separately. A mixed mount advertises sort/ETag/cursor only when all mounted resource types enable the feature. Bulk, general PATCH and general filter remain false until broader protocol and independent adapter acceptance (R6.7-R6.10). Existing bounded operations remain available. See [R6.1](../roadmap/r6-01-capability-discovery.md).

## R7 C.3 bounded discovery decision

Host diagnostics now distinguish native and generic bounded contracts per resource, root search methods/filters, and optional versus required User active assignment. General filter and PATCH flags remain false: independent raw filter 7/8, adapted 8/8 is limited synthetic evidence; root filters are bounded, custom resource extensions remain incomplete, and full upstream conformance has not passed. These diagnostics are not new wire fields or verification claims. See [R7 C](../roadmap/r7-patch-c.md).
