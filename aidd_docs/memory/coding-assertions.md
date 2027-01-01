# Coding Assertions

## Gates

| Command | When | Proves |
| --- | --- | --- |
| `swift test` | before a commit | the rules of `MoulineCore` hold |
| `gitleaks git` | before a push | no known secret pattern in the commits |
| read the diff, the pictures and the commit messages | before a push | nothing personal, which `gitleaks` does not look for |

## Prerequisites

- No hook and no CI runs these gates: run them by hand.
