# ADR 0011: Discovery must not overstate protocol capabilities

Status: Accepted for the experiment

Expose only resources implemented by the experiment. Do not mount default discovery routes that might advertise Groups, schema extensions or general operations not implemented here. Keep capability declarations explicit and covered by HTTP assertions. The limited PATCH and equality filter remain experimental with general capability flags disabled. Do not treat a green discovery suite as full protocol compliance.

Discovery requires an authenticated synthetic credential and returns identical non-sensitive metadata for every authorized fixture directory. Production authentication, tenant-dependent schema selection, full attribute support, and discovery configuration must be evaluated before releasing an adapter.
