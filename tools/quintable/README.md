# Quintable (experimental)

Independent Ruby toolkit for offline replay of Quint MBT traces. Not affiliated
with the Quint project. No SCIM or Rails dependencies. Not published.

Pass explicit named actions and a state observer to `Quintable::Replay`.
Use a fresh implementation per trace. The observer returns decoded Ruby values
with the original model variable names. Maps and records become Hash, tuples
and lists become Array, sets become Set, big integers become Integer. Sum types
remain records; `Some` picks are decoded and `None` picks are omitted. Unknown
ITF tags fail before any action executes. This is a projection, not a lossless
ITF codec. Snapshots in diagnostics must contain synthetic data only.

Run `ruby test/quintable_test.rb` without Quint. The next gate is generating
fresh version-pinned traces with the real Quint CLI. No automatic network
installation or model-checking/proof claims. Compare with `quint_driver` before
expanding beyond replay; do not reimplement its Ruby evaluator or Hegel engine
without a demonstrated need.
