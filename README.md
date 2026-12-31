# What Does the Fed(eral Reserve) Say?

![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-blue?logo=powershell)
![Forgejo Actions](https://img.shields.io/badge/Forgejo-Actions-FB923C?logo=forgejo)
![Nix](https://img.shields.io/badge/Nix-Flake-5277C3?logo=nixos)
![License](https://img.shields.io/badge/License-GPL%20v3-blue)

A PowerShell script that scrapes the Federal Reserve's H.15 release page for the current effective federal funds rate and writes it as JSON to `rate.html`, which is served by GitHub Pages. A scheduled Forgejo Actions workflow runs the script, commits the result to the Forgejo repository, and Forgejo's push mirror carries the commit to GitHub.

## Table of Contents

- [Requirements](#requirements)
- [Usage](#usage)
  - [PowerShell](#powershell)
  - [Forgejo Actions](#forgejo-actions)
  - [Nix Flake (deprecated systemd service)](#nix-flake-deprecated-systemd-service)
- [Nix Module Options](#nix-module-options)
- [License](#license)

## Requirements

- PowerShell 5.1 or later
- For the scheduled workflow:
  - A Forgejo Actions runner with the `nixos` label (host executor, `nix` on `PATH`)
  - A push mirror from the Forgejo repository to GitHub

## Usage

### PowerShell

Run the script to fetch the latest rate and write it to a file (relative to the current directory):

```powershell
.\getrate.ps1 -Path "<output-file-path>"
```

**Real examples:**

```powershell
# Fetch the latest Fed rate and write it to .\rate.html
.\getrate.ps1

# Same, but write to a custom path
.\getrate.ps1 -Path "data/rate.json"
```

The file contains a JSON payload like:

```json
{
  "rate": "4.14",
  "date": "2026-Dec-14",
  "seed": 295225402,
  "source": "https://www.federalreserve.gov/releases/h15/"
}
```

`seed` is a random nonce so that every run produces a unique change.

> **Deprecated:** `-TokenPath "<path-to-github-pat>"` still commits the payload directly to GitHub through the Git Data API (see [Reference.md](Reference.md)). It exists only for the deprecated systemd service and will be removed with it.

### Forgejo Actions

The workflow at [`.forgejo/workflows/update-rate.yml`](.forgejo/workflows/update-rate.yml) runs every hour from 05:00 to 17:00 UTC, Monday to Friday, and can be started by hand from the Actions tab. Each run:

1. Clones `main` from Forgejo.
2. Runs `getrate.ps1 -Path rate.html` with PowerShell from nixpkgs.
3. Commits `rate.html` with the message `<date> - <seed>` and pushes to `main`.
4. Forgejo's push mirror then syncs the commit to GitHub.

Setup:

| Setting | Where | Notes |
|---|---|---|
| Actions enabled | Repository → Settings → Units | Required |
| Push mirror to GitHub | Repository → Settings → Mirror settings | Enable **Sync when commits are pushed** so each update reaches GitHub Pages promptly |
| `RELEASE_TOKEN` secret | Repository → Settings → Actions → Secrets | Optional; a Forgejo token with write access, used if the automatic token may not push to `main` |

### Nix Flake (deprecated systemd service)

> **Deprecated:** the NixOS module and its systemd timer are superseded by the Forgejo Actions workflow above. Enabling it now emits an evaluation warning, and it will be removed in a future release.

Add the flake as an input, then wire the NixOS module into your configuration:

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-<version>";
    whatdoesthefedsay = {
      url = "github:jimurrito/whatdoesthefedsay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, whatdoesthefedsay, ... }: {
    nixosConfigurations."<hostname>" = nixpkgs.lib.nixosSystem {
      system = "<arch>";
      modules = [
        whatdoesthefedsay.nixosModules.default
        {
          services.wdtfs = {
            enable = true;
            interval = "<systemd-calendar-expression>";
            keyPath = "<path-to-token-file>";
          };
        }
      ];
    };
  };
}
```

**Real example:**

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    whatdoesthefedsay = {
      url = "github:jimurrito/whatdoesthefedsay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, whatdoesthefedsay, ... }: {
    nixosConfigurations."myhost" = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        whatdoesthefedsay.nixosModules.default
        ({ config, ... }: {
          services.wdtfs = {
            enable = true;
            # every hour 05:00 - 17:00, Mon-Fri
            interval = "Mon..Fri *-*-* 05..17:00:00";
            keyPath = config.age.secrets.wdtfs_key.path;
          };
        })
      ];
    };
  };
}
```

## Nix Module Options

| Option | Type | Default | Description |
|---|---|---|---|
| `services.wdtfs.enable` | bool | `false` | Enable the WDTFS scheduled service (deprecated) |
| `services.wdtfs.keyPath` | string | `"/root/wdtfs-key"` | Path to a plain-text file containing the GitHub PAT |
| `services.wdtfs.interval` | string | `"daily"` | How often to run. Accepts any systemd calendar expression |

## License

This project is licensed under the [GNU General Public License v3](LICENSE.md).
