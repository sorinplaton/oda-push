# oda-push

Copies manually downloaded VCF 9.1 binaries from a Linux machine into the right
component folders of a VCF Offline Depot Appliance (ODA).

![flow](docs/flow.svg)

The script runs on the **source machine** and is interactive. It first shows
what it would copy, and copies only after you type `yes`.

## Requirements

| Where | What |
|---|---|
| Source machine | Linux with `bash`, `ssh`, `sha256sum`, `numfmt` (coreutils), and network access to the appliance on port 22 |
| Appliance | A login that is allowed to use `sudo`. If sudo needs a password, the script asks for it once. No rsync needed. |
| Depot | The depot metadata (`PROD/metadata`) must already list the version you copy. See [docs/ODA-COMMANDS.md](docs/ODA-COMMANDS.md). |

## Use

```bash
git clone <this repo> && cd oda-push
./oda-push.sh
```

It asks for:

1. **Source folder**: the folder that holds the downloaded component folders
   ("Cloud proxy", "VCF Installer", "VMware NSX", ...).
2. **Appliance address** and **login** (default `admin`).
3. **Depot root** on the appliance (default `/var/www/build`).
4. Whether to also copy folders the depot does not serve.
5. Whether to save the answers in `oda-push.conf` for next time.

Then:

- **Step 1, check only.** Lists each file to copy and its target, how many are
  already there, and the total size against free space. Nothing is changed.
- **Step 2, copy.** Starts only after you type `yes`.

Run the appliance-side checks in [docs/ODA-COMMANDS.md](docs/ODA-COMMANDS.md)
before the first run and after each copy.

## Passwords

- **ssh password**: typed once at the connect step, if the appliance asks.
- **sudo password**: asked once, only if sudo on the appliance needs one. It is
  kept in memory for the run, sent over the ssh connection, and never written
  to `oda-push.conf`, the logs or a command line.

## What it guarantees

- A file already on the appliance with the same size is skipped.
- A file with the same name but a different size is reported and left alone.
- Nothing is overwritten and nothing is deleted.
- Each copied file is verified with sha256, then set to `nginx:nginx`, mode 750.
- It exits non-zero if any file had a problem.

## Files kept in this folder

| File | Content | In git |
|---|---|---|
| `oda-push.conf` | Saved answers: source folder, appliance address, login, depot root. Never a password. | no |
| `logs/` | One log per run | no |
| `oda-push.conf.example` | Format of the saved answers | yes |

## Folder mapping

Source folder name to component folder under `<depot>/PROD/COMP/`:

| Source folder | Component folder | Files taken |
|---|---|---|
| Cloud proxy | VCF_OPS_CLOUD_PROXY | all |
| Fleet Lifecycle | VCF_FLEET_LCM | all |
| Identity broker | VIDB | all |
| License server | VCF_LICENSE_SERVER | all |
| Log management | VRLI | all |
| Real-time metrics | VCF_OBSERVABILITY_DATA_PLATFORM | all |
| Real-time metrics store | VCFMS_METRICS_STORE | all |
| Salt master | VCF_SALT | all |
| Salt RaaS | VCF_SALT_RAAS | all |
| SDDC Lifecycle | VCF_SDDC_LCM | all |
| Software Depot | DEPOT_SERVICE | all |
| Telemetry | TELEMETRY_ACCEPTOR | all |
| VCF Automation | VRA | all |
| VCF Installer | SDDC_MANAGER_VCF | all |
| VCF Operations | VROPS | all |
| VCF Operations for networks | VRNI | `*.bundle`, `*.json` |
| VCF Operations HCX | HCX | `*bundle*.tar.gz` |
| VCF service - Migration service engine | VCF_SERVICE_VCD_MIGRATION_BACKEND | all |
| VCF services runtime | VSP | all |
| VMware ESX | ESX_HOST | `VMware-VMvisor-Installer-*.iso` |
| VMware NSX | NSX_T_MANAGER | `nsx-unified-appliance-*.ova`, `*.mub`, `*.pub` |
| VMware vCenter | VCENTER | `*-updaterepo.zip`, `VMware-VCSA-all-*.iso` |

Any other folder (Tools, Remote Console, Consumption CLI, NSX edge images and
so on) is not a depot component. It is skipped, or copied to
`<depot>/manual/<source folder name>/` if you answer `y` to question 4.

To change the mapping, edit the `MAP` block at the top of `oda-push.sh`.

## Limits

- Binaries only. The script does not create or update depot metadata.
- The ESX patch store (`ESX_HOST/patch-store`) is not built from the ESX depot
  zip; use the VCF Download Tool for that.
- The mapping was written for the 9.1.2 download layout.
