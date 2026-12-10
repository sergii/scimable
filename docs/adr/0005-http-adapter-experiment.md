# ADR 0005: Keep HTTP experiments outside the published core

Status: Accepted for the experiment

Use Scimitar's ResourcesController extension hooks to dispatch requests to the independent provisioning contract. Resolve fixture credentials using the documented token authenticator; the dispatcher resolves and authorizes the scope before storage access. Keep fixtures and Rails dependencies in experiments/scimitar, outside the gem package.

Do not implement a competing general SCIM parser or advertise unimplemented capabilities. Unsupported operations remain unexposed or explicitly rejected. A production adapter must provide accurate discovery, complete supported resource semantics, secure credential management and persistent authorization/isolation tests. The experiment is intentionally not a production server.
