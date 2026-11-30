# GH_Tools

Tools für Github

- Pfad: `~/tools/GH_Tools`
- Erstellt: 2026-11-30
- Version: 0.2.0
- Remote: https://github.com/bugfrei/GithubTools

## ght.ps1 – `gh` mit Argument-Completer (PowerShell)

`ght` ist ein 1:1-Durchreicher an `gh` (gleiche Befehle, Parameter, Optionen) mit Tab-Completion:

```powershell
ght pr list
ght pr merge <Tab>                  # offene PRs: Nummer, Tooltip = Titel [Branch] (Autor)
ght pr merge 12 --merge --delete-branch
ght run watch <Tab>                 # laufende Runs
ght issue close <Tab>               # offene Issues
ght secret set <Tab>                # vorhandene Secret-Namen (neue Namen frei tippen)
```

### Einbindung

In `$profile` eintragen:

```powershell
. ~/tools/GH_Tools/ght.ps1
Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete   # zeigt Beschreibung/Titel im Menü
```

### Funktionsweise

- **Befehle, Unterbefehle, Flags** (inkl. Beschreibung) kommen live von `gh __complete` – immer identisch zu `gh`, auch nach gh-Updates.
- **Werte, die gh nicht liefert**, ergänzt `ght.ps1` dynamisch (Cache 20 s, `-R/--repo` wird berücksichtigt):

| Befehl | Werte |
|---|---|
| `pr <checkout, checks, close, comment, diff, edit, lock, merge, ready, reopen, revert, review, unlock, update-branch, view>` | PR-Nummer (State je nach Befehl) |
| `issue <close, reopen, view, edit, comment, delete, develop, lock, pin, transfer, …>` | Issue-Nummer; `transfer` zusätzlich Ziel-Repo |
| `run <view, watch, cancel, rerun, delete, download>` | Run-ID (`watch`/`cancel`: nur aktive) |
| `secret <set, delete>` | Secret-Namen (berücksichtigt `--env/--org/--user/--app`) |
| `variable <get, set, delete>`, `workflow <run, view, enable, disable>`, `release <view, delete, download, edit, …>`, `label <delete, edit>`, `gist <view, edit, delete, …>`, `cache delete`, `repo <view, clone, fork, …>` | jeweiliger Name / Tag / ID |
| Flags `-R/--repo`, `--base/--head/--branch`, `--assignee/--author`, `--label`, `--milestone`, `--workflow`, `--env`, `--codespace` | Repos, Branches, Benutzer (`@me`), Labels, Milestones, Workflows, Environments, Codespaces |

Weitere Provider lassen sich in `ght.ps1` über `$global:GhtPositional` (Positionsargumente) und `$global:GhtFlagProviders` (Flag-Werte) ergänzen.

### Hinweise

- Ist ein Provider leer (z. B. keine offenen PRs, kein Repo im Verzeichnis), fällt PowerShell auf die Dateivervollständigung zurück.
- fzf wird nicht benötigt: Jede Auswahl ist über ein Positionsargument abgedeckt.
