# Codebase Map

## Areas

- `Sources/Sensors`: the chip sensors, the heat level and the speed measurement, in C.
- `Sources/MoulineCore`: readings, states, history and report, without any interface.
- `Sources/Mouline`: the interface and the commands.

## Entry points

- `Sources/Mouline/main.swift` runs a command or opens the app.
