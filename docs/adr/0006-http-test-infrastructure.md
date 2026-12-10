# ADR 0006: Explicit isolated Rails request-test configuration

Status: Accepted for experiment

The initial HTTP run 48265233536 failed before reaching assertions: ActiveRecord query-cache middleware attempted to load a missing database configuration. Configure SQLite in memory in the test application only, with no tables or migrations. This is infrastructure for the Rails request stack, not a decision about the gem's persistence layer. Disable browser CSRF checks in the test-only bearer-authenticated application; production applications must scope this decision to non-cookie-authenticated endpoints. Keep the core gem independent of SQLite, ActiveRecord and Rails.

Re-run the existing acceptance tests unchanged before extending resource operations. Do not report success until HTTP assertions execute and pass.
