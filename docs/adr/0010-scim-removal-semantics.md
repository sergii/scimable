# ADR 0010: Separate protocol removal from host deletion

Status: Accepted for the experiment

A resource deactivation (PATCH active=false) and a SCIM DELETE have distinct observable outcomes. A deactivated resource remains addressable. A successfully removed resource must no longer be returned by GET or search. The host application decides whether access revocation, retention, soft deletion or physical deletion is appropriate; the protocol layer must not mandate deletion of unrelated records.

The synthetic adapter retains a detached inactive record after removal solely to demonstrate the boundary. It does not model production persistence or legal retention. Retained records are not returned through the fixture's SCIM API. Keep scoped authorization and validation before writes; test rejected mutations and no partial changes. Persistence transactionality and concurrent mutation semantics remain future acceptance gates.
