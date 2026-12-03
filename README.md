# powershell_home

A modular, profile-based environment for **PowerShell 7**.

`powershell_home` replaces a monolithic `$PROFILE` with a small framework. Reusable
building blocks (**Core** modules) and features (**App** modules) are kept in separate
folders. Each **profile** lists the modules it wants to load and adds its own variables,
functions, aliases, welcome screen and main menu.

---

## Table of contents

- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Repository layout](#repository-layout)
- [How it works](#how-it-works)
- [Configuring a profile](#configuring-a-profile)
- [Included modules](#included-modules)
- [Creating a module](#creating-a-module)
- [Design rules](#design-rules)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [License](#license)

---

## Features

- **Profile-based**: several profiles can live side by side (work, personal, demo…),
  each with its own modules, configuration and saved data.
- **Modular loading**: choose which Core and App modules load by editing two text files.
- **Layered architecture**: Core modules never depend on App modules, which keeps
  the foundations stable and reusable.
- **Same layout everywhere**: every module, and every profile, uses the same
  `variables.ps1` → `functions.ps1` → `alias.ps1` structure.
- **Interactive menus**: CLI menus defined in JSON, with keyboard shortcuts and submenus.
- **SQLite storage**: a shared database layer (based on PSSQLite) used by apps.
- **Custom welcome screen**: an ASCII logo and greeting for each profile.

---

## Requirements

| Requirement | Notes |
|---|---|
| **PowerShell 7+** (`pwsh`) | Windows PowerShell 5.1 is **not** supported. Check with `$PSVersionTable.PSVersion`. |
| **Windows** | Paths and several helpers (`free`, `ports`, …) assume Windows. |
| **PSSQLite** module | Needed by the `database` Core and by every app that stores data (`memo`, `sailor`). |
| Local LLM server *(optional)* | Only for the `llm` app. The default endpoint is `http://localhost:1234` (e.g. LM Studio). |

Install PowerShell 7: <https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows>

Install PSSQLite:

```powershell
Install-Module PSSQLite -Scope CurrentUser
```

---

## Installation

### 1. Clone the repository

```powershell
git clone https://github.com/Elastrik/powershell_home.git
cd powershell_home
```

### 2. Back up your current profile

> **Warning**: `install.ps1` **overwrites** your PowerShell `$PROFILE` file.
> Back it up first if it contains anything you want to keep.

```powershell
if (Test-Path $PROFILE) { Copy-Item $PROFILE "$PROFILE.bak" }
```

### 3. Run the installer

From a PowerShell 7 session:

```powershell
./install.ps1
```

You will be asked for a **profile name** (for example `Work`). The installer then:

1. Creates `home/profile/<Name>/` with its `config/` and `persistent/` folders.
2. Creates default `core.txt` and `app.txt` files.
3. Creates the profile configuration files: `variables.ps1`, `functions.ps1`,
   `alias.ps1`, `logo.ps1`, `welcome.ps1` and `main.menu.json`.
4. Writes this single line to your `$PROFILE`:

   ```powershell
   . "<path-to>\powershell_home\launcher.ps1" -ProfileName "<Name>"
   ```

### 4. Choose your modules

The new profile loads the Core modules `menu`, `database` and `welcome`, and the
`sailor` app. Edit `home/profile/<Name>/core.txt` and `app.txt` to add or remove
modules (see [Included modules](#included-modules)). Every Core module required by an
app must be listed in `core.txt`.

### 5. Restart your terminal

Open a new PowerShell 7 session. Your profile loads automatically and shows its
welcome screen.

### Switching profiles

To use another profile, change the `-ProfileName` argument in your `$PROFILE`, or run
`install.ps1` again to create a new profile.

---

## Repository layout

```text
powershell_home/
├── core/                    # Core modules: technical foundations (never depend on app/)
│   ├── database/            # SQLite access layer (DataBaseManager class)
│   ├── menu/                # Interactive CLI menus (Menu / MenuItem classes)
│   ├── welcome/             # Welcome screen (Welcome class)
│   └── profile/
│       ├── apploader.ps1    # Loads everything, in order
│       └── common/config/   # Shared variables/functions/aliases, loaded first
├── app/                     # App modules: features (may depend on core/)
│   ├── llm/                 # Chat client for a local LLM server
│   ├── memo/                # Notes and reminders stored in SQLite
│   └── sailor/              # Gamified navigation toolkit (own internal core/ and app/)
├── home/
│   └── profile/<Name>/      # User profiles (local only, ignored by git)
├── install.ps1              # Creates a new profile and sets up $PROFILE
├── launcher.ps1             # Entry point called from $PROFILE
└── architechture.txt        # Architecture reference
```

> `home/` is listed in `.gitignore`: your profiles and their saved data stay on your
> machine and are never committed.

See [`architechture.txt`](architechture.txt) for a more detailed view.

---

## How it works

```text
$PROFILE
  └─ launcher.ps1 -ProfileName <Name>
       ├─ sets global paths ($PSConfigRoot, $profile_path, …)
       └─ core/profile/apploader.ps1
            1. core/profile/common/config   shared variables, functions, aliases
            2. Core modules                 in the order listed in core.txt
            3. App modules                  in the order listed in app.txt
            4. home/profile/<Name>/config   profile variables, functions, aliases
```

All Core modules load before any App module. The profile configuration loads last, so
it can override anything defined earlier.

Each module (and the profile itself) loads its configuration in this order:

```text
config/variables.ps1  →  config/functions.ps1  →  config/alias.ps1
```

---

## Configuring a profile

Everything for a profile is in `home/profile/<Name>/`:

| File | Purpose |
|---|---|
| `core.txt` | Core modules to load, one per line, as paths relative to `core/`. Lines starting with `#` are ignored. |
| `app.txt` | App modules to load, one per line, as paths relative to `app/`. |
| `config/variables.ps1` | Profile variables (name, paths, default location, …). |
| `config/functions.ps1` | Your own functions. |
| `config/alias.ps1` | Your own aliases. |
| `config/logo.ps1` | ASCII logo and its colors (`$profile_logo`, `$profile_logo_colors`). |
| `config/welcome.ps1` | What is shown when a session starts. |
| `config/main.menu.json` | Main menu, opened with `mm` (alias of `mainmenu`). |
| `persistent/` | Data saved by apps (SQLite databases, …). |

### Main menu example

```json
{
  "title": "~~ Work ~~",
  "subtitle": "What do you want to do?",
  "color": "Cyan",
  "options": [
    { "key": "M", "label": "Memos",       "command": "memo",  "color": "Yellow" },
    { "key": "L", "label": "Chat with LLM", "command": "llm", "color": "Magenta" },
    { "key": "Q", "label": "Quit",        "command": "exit",  "color": "Gray" }
  ]
}
```

An option can also open a submenu by pointing `submenu` to another `.menu.json` file.

---

## Included modules

### Core

| Module | Description | Commands |
|---|---|---|
| `menu` | JSON-defined interactive CLI menus, with submenus. | `mainmenu` (`mm`) |
| `database` | SQLite wrapper (`DataBaseManager`) built on PSSQLite. | `dbcreate`, `dbtables` |
| `welcome` | Shows the profile logo and greeting at startup. | `Welcome` |
| `profile/common` | Unix-style helpers loaded for every profile. | `ll`, `la`, `touch`, `mkcd`, `head`, `tail`, `grep`, `which`, `df`, `free`, `myip`, `ports`, … |

> **Note**: `profile/common` redefines several common commands (`ls`, `cat`, `rm`, `cp`,
> `mv`, `mkdir`, `pwd`, …) with Unix-style behavior. Remove or adjust them in
> `core/profile/common/config/alias.ps1` if you prefer the PowerShell defaults.

### App

| App | Description | Commands | Requires |
|---|---|---|---|
| `memo` | Notes and reminders stored in SQLite, with an interactive menu. | `memo`, `memoRappels`, `memoRappelsEchus` | `menu`, `database` |
| `llm` | Chat client for a local LLM server (default `http://localhost:1234`). | `llm` | — |
| `sailor` | Gamified navigation toolkit: bookmark folders as "docks", earn rewards, manage a wallet and a bag, trade with a merchant, plus mini-apps. | `Dock`, `setDock`, `Wallet`, `Bag`, `Merchant`, `bigfish` (`bf`), `cargo`, `shortcut` (`scut`) | `menu`, `database` |

Most commands accept a `help` argument, for example `cargo help` or `bigfish help`.

> The interface text of the apps is currently in **French**.

---

## Creating a module

### Core module

```text
core/<module>/
├── core.ps1               # Entry point: loads config/ (and classes, if any)
└── config/
    ├── variables.ps1
    ├── functions.ps1
    └── alias.ps1
```

### App module

```text
app/<app>/
├── app.ps1                # Entry point
├── config/
│   ├── variables.ps1
│   ├── functions.ps1
│   └── alias.ps1
└── modules/               # Optional internal structure
    ├── core/              # Internal foundations of the app
    └── app/               # Sub-applications
```

Then add the module name to the `core.txt` or `app.txt` of each profile that should
load it.

---

## Design rules

These rules keep the framework predictable. Please follow them when contributing.

1. **Core never depends on App.** This also applies inside an app's `modules/core/`
   and `modules/app/` folders.
2. **Loading order**: `variables.ps1` → `functions.ps1` → `alias.ps1`.
3. **Naming**: always `variables.ps1` (plural), including in profiles. Never
   `variable.ps1`.
4. **No duplicates**: do not redefine a function, variable or alias that already
   exists in another module.
5. **Shared Core checks stay in the Core**: for example, the PSSQLite check is done only
   in `core/database`.

---

## Troubleshooting

| Problem | Solution |
|---|---|
| Nothing loads when PowerShell starts | Make sure you are using **`pwsh`** (PowerShell 7), not Windows PowerShell 5.1, and that `$PROFILE` contains the `launcher.ps1` line. |
| Warning that PSSQLite is missing | Run `Install-Module PSSQLite -Scope CurrentUser`, or `core/database/install.ps1`. |
| An app fails to load or cannot find a class | Check that every Core module it requires is listed in the profile's `core.txt`. |
| Scripts are blocked | Allow local scripts: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`. |
| `llm` cannot connect | Start your local LLM server, or change the API URL used by the app. |
| Wrong profile loads | Check the `-ProfileName` value in `$PROFILE`. |

---

## Contributing

Issues and pull requests are welcome.

1. Fork the repository and create a feature branch.
2. Follow the [design rules](#design-rules) and the existing module layout.
3. Test your changes in a separate profile before opening a pull request.
4. Describe what you changed and which modules are affected.

---

## License

This project is released under the [MIT License](LICENSE).
