# Project Brief

## Purpose

- What it does: `README.md`.
- Why it exists: Activity Monitor shows neither that macOS slows the Mac down, nor the fans, nor which conversation started a program. It keeps no history either.

## Domain language

- *Reading* and *consumer* are defined in `Sources/MoulineCore/Reading.swift`, *look* in `Sources/MoulineCore/Reader.swift`, the states in `Sources/MoulineCore/Guide.swift`.

## Business rules

- Words first: the cause comes as a sentence, the figures below it.
- When each state is shown, and its limits: `Verdict` in `Sources/MoulineCore/Reading.swift`.
- Which conversation, app or tool answers for a program: `owner` in `Sources/MoulineCore/ProcessTable.swift`.
- What the history may hold: the privacy part of `README.md`.

## Out of scope

- Fan control: it needs administrator rights and a permanent helper.
- Notifications: they do not help to find the cause.
- Importing the power history of macOS: Mouline records its own readings.
