# Mouline

*"Ça mouline", in French: what you say of a computer that works slowly and painfully.*

A Mac menu bar app that says why your Mac is slow, and who is using it: which Claude Code conversation, app or command line tool.

- **The menu bar** shows a word as soon as something is wrong.
- **The panel** gives the cause in one sentence, the main figures, the five biggest consumers, and curves over the period you choose, from 5 minutes to 24 hours. Move the pointer over the curves to bring the whole panel back to that moment.
- **The history** keeps one reading per minute, for good, in plain files that a person, a script or an AI agent can read years later. `--report` sums up any period.

<img src="assets/panel.png" width="400" alt="The panel: the Mac is very busy, five consumers with their cores and memory, and the curves of the last 24 hours, slowed down before a restart.">

It recognises five states: macOS slows the Mac down by mistake (see below), macOS slows it down because it is hot, memory is full, the processor is busy, or all is well.

## Install

You need a Mac with Apple silicon, macOS 26 and Xcode with Swift 6.2. `./install.sh` builds, signs and copies the app to `~/Applications`.

The app speaks English and French. It has only been tried on a MacBook Pro M1 Max: on another chip, a sensor with another name shows `?`. Only the conversations of Claude Code are told apart: another AI agent counts as an app or a tool.

## Ask an AI agent what slowed your Mac down

```sh
~/Applications/Mouline.app/Contents/MacOS/Mouline --report 2026-12-31
```

The report says how the Mac was doing, which conversations, apps and tools computed, with which programs, and when. It takes a day, a month, a year, or two moments. `--help` explains it all, and the app writes the same page next to the history, in `~/Library/Application Support/Mouline`.

## Privacy

Nothing leaves your Mac. The history holds the titles of your Claude Code conversations, the names of the programs they started and the folders they worked in, never the rest of a command line. Only your user account can read it.

## The bug that started it

During sleep, macOS stops the fans and limits the power of the processor for its short wake-ups. One day a Mac crashed, restarted, and fell asleep at the login screen. This mode stayed on after the login: fans stopped and about 8 W instead of 50, for days, until the next restart. Mouline recognises it: the Mac is awake and its power limited, yet no fan is asked to turn.

macOS keeps the history that showed it, readable without special rights: `/private/var/db/powerlog/Library/BatteryLife`, tables `SMC_InstantKeyValues` and `SMC_InstantLookUpTable` (`F0Ac` fan, `xPPT` limit in watts, `TCMz` temperature).

## Develop

- `swift test` runs the tests.
- `Scripts/make-icon.swift` draws the icon.
- `.build/debug/Mouline --capture panel.png` draws the panel without opening it. `--dark` makes it dark, `--history <folder>` takes other readings, `--hover 700` shows reading number 700, `-period 300` shows the curves of the last 300 seconds, `-AppleLanguages "(fr)"` changes the language.

## License

[MIT](LICENSE)
