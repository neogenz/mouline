# Architecture

## Stack

- Swift and SwiftUI, with C for the sensors.

## Decisions

- The history is plain files. macOS erases its system log, and a database means more code, while any script or agent can read lines.
- The memory of other accounts' programs stays unknown: `top` knows it, but costs far more computing than `ps`.

## Gotchas

- Renaming a state or a required field, removing a state, or adding a required field makes older history lines unreadable. Any other field renamed or removed loses its past values without a word.
- What protects the history: the tests on its first version and on the guide, in `Tests/MoulineCoreTests/MoulineCoreTests.swift`.
- Some sources are undocumented and can change with an update: see the comments in `Sources/Sensors/sensors.c`, `Sources/MoulineCore/ProcessTable.swift` and `Sources/MoulineCore/Conversations.swift`.
- The open panel takes live readings of its own, which are never saved.

## Flow

```mermaid
flowchart LR
  look[Look at programs] --> reading[Reading]
  sensors[Sensors] --> reading
  reading --> history[(Daily file)]
  reading --> panel[Panel]
  history --> panel
  history --> report[Report]
```
