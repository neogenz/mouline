/// The one description of the history and its commands: printed by `--help`, and written next to the files.
public enum Guide {
    public static func text(command: String) -> String {
        """
        # What slowed this Mac down, and who

        Mouline writes one line per minute here while it is open, and keeps them for good. This page is for whoever looks into them later, person or AI agent.
        Nothing leaves this Mac. The files hold the titles of Claude Code conversations and folder names: read them before you share them.

        ## Start with a report

            "\(command)" --report                                      the last 24 hours
            "\(command)" --report 2026-12-31                           a day, a month (2026-12) or a year (2026)
            "\(command)" --report 2026-12-31T14:00 2026-12-31T16:00    from one moment to another

        It says how the Mac was doing, which conversations, apps and tools computed, with which programs, and when.
        `--reading` prints the present state as JSON.

        States, worst first:
        - `stuckInSleepMode`: macOS stopped the fans and limits the power, as it does during sleep, and by mistake it stays that way.
          It is felt under load. With little to do, a core still reaches its full speed, and macOS ends up lifting the limit:
          the state then reads `normal` until the next load. Only a `fanTargetRPM` above 0 shows that it is over.
          What ended it the one time it was seen: a restart. Type the password right away, so that the Mac does not fall asleep at the login screen.
        - `hot`: macOS slows the Mac down to cool it.
        - `memoryFull`: macOS reports critical memory pressure.
        - `busy`: nearly all allowed cores are busy, or twice as many programs as cores are waiting.
        - `normal`: none of these. Also when macOS wakes the Mac for a moment during its sleep, with the fans stopped and the power limited on purpose.

        ## The files

        One file per day, `YYYY-MM-DD.jsonl`, one JSON object per line. Older than three days: `YYYY-MM-DD.jsonl.gz`, to read with `gzcat`.
        Skip a line that is not valid JSON: the Mac crashed while it was written.

        - `date`: end of the time covered, in local time. `seconds`: how long that is, sleep excluded. A hole means: Mac asleep or off, or Mouline closed.
        - `verdict`: the state above, as shown at that time
        - `speedGHz`, `fullSpeedGHz`: measured speed of the fast cores, and the one they can reach
        - `busyCores`, `totalCores`: cores busy on average, and present. `allowedCores`: macOS takes some away to save power or to cool down.
        - `loadAverage`: programs computing or waiting for a core, average of the last minute
        - `powerLimitWatts`: what macOS allows the processor; 255 means no limit
        - `fanRPM`, `fanTargetRPM`: speed of the faster fan, and what macOS asks for
        - `chipCelsius`; `heatLevel`: 0 normal, 1 moderate, 2 heavy, 3 and 4 critical
        - `memoryUsedGB`, `swapUsedGB`; `memoryPressure`: 1 normal, 2 high, 4 critical
        - `bootDate`: last start of the Mac; it changes at each restart
        - `consumers`: who used at least 0.05 core or 1 GB, most computing first
          - `name`: title of the conversation at that time, app, or tool with its folder. `macOS` is the system itself.
          - `conversation`: session id of the Claude Code conversation, absent for the others. Its transcript is `~/.claude*/projects/*/<id>.jsonl`, until Claude Code deletes it.
          - `folder`: where the conversation or the tool was opened, absent for apps
          - `cores`: cores used on average. Times `seconds`, divided by 3600: core-hours.
          - `memoryGB`: memory held, even what macOS compressed or moved to disk, so the sum can exceed `memoryUsedGB`. Also 0 when macOS does not tell: programs of another account, such as `WindowServer`.
          - `programs`: the same for each program it started, with the script (`node vitest`) and the folder it worked in.
            `ended commands` lasted less than ten seconds or so: macOS only keeps their total. `small programs`: less than 0.05 core and 1 GB each.
            `kernel and unnamed`: the kernel, and programs of the system that ended.

        A server left in the background still counts for the conversation that started it, until that conversation closes. Then it is a tool of its own, or `macOS` for a command of macOS such as `log`.
        """
    }
}
