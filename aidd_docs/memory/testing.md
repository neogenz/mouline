# Testing

## Layers

| Change | Test |
| --- | --- |
| `MoulineCore` | a test in `Tests/MoulineCoreTests/MoulineCoreTests.swift` |
| the interface | no test: draw the panel with `--capture`, see `README.md` |

## Conventions

- Some tests read the real Mac, which must be awake.
- Narrowest run: `swift test --filter <test name>`
