# Codex Remote Control Repair

One-file macOS repair tool for Codex Remote Control connection failures between Macs.

It is designed for cases where two Macs use the same ChatGPT/Codex account but Remote Control fails with errors like:

```text
Remote-control client has been revoked
localEnrollmentClientId=cli_...
token_invalidated
```

## Quick Fix

Run this on **each Mac** that participates in Remote Control:

```bash
curl -fsSL https://raw.githubusercontent.com/Four-JJJJ/codex-remote-control-repair/main/codex-remote-control-repair.sh -o /tmp/codex-remote-control-repair.sh
bash /tmp/codex-remote-control-repair.sh repair
```

Then open Codex on both Macs, sign in if prompted, refresh/add the Remote Control devices, and connect to the newly listed device.

## Diagnose Only

Use `doctor` when you only want to inspect the current state:

```bash
curl -fsSL https://raw.githubusercontent.com/Four-JJJJ/codex-remote-control-repair/main/codex-remote-control-repair.sh -o /tmp/codex-remote-control-repair.sh
bash /tmp/codex-remote-control-repair.sh doctor
```

`doctor` does not modify your Codex state.

## What It Fixes

Codex Desktop can keep stale Remote Control client enrollment state in:

```text
~/.codex/.codex-global-state.json
```

When the service has revoked that client, the app can keep retrying the same dead client id and fail with:

```text
Remote-control client has been revoked
```

This tool:

- backs up `~/.codex/.codex-global-state.json`;
- removes stale Remote Control client enrollment entries;
- removes old `remote-control:` selected host, auto-connect, and project records;
- clears local `remote_control_enrollments` from `~/.codex/state_5.sqlite`;
- removes stale daemon socket/pid files;
- restarts `codex app-server daemon`;
- enables Remote Control again.

## Safety

The script does **not** delete:

- ChatGPT/Codex account tokens;
- project files;
- Git repositories;
- shell configuration;
- application binaries.

Before changing global Codex state, it creates a backup next to the original file:

```text
~/.codex/.codex-global-state.json.bak-remote-control-YYYYMMDD-HHMMSS
```

## Verification

After running `repair` on both Macs:

1. Open Codex on both machines.
2. Sign in if prompted.
3. Open Remote Control settings.
4. Refresh or add devices.
5. Connect to the newly listed device in each direction.

If it still fails, run:

```bash
bash /tmp/codex-remote-control-repair.sh doctor
```

In the recent logs, the important signal is:

```text
localEnrollmentClientId=...
```

If it is still the same revoked `cli_...` value after repair, quit Codex fully and run `repair` again.

## Version Issues

Remote Control is sensitive to Codex CLI/app-server version mismatches. `doctor` prints:

```bash
codex --version
codex app-server daemon version
```

If one machine shows an old alpha app-server such as `0.135.0-alpha.1` while the other is on a stable `0.136.0`, update or reinstall Codex CLI/runtime on the older machine, then run `repair` again.

## Local Usage

From a cloned repo:

```bash
bash codex-remote-control-repair.sh doctor
bash codex-remote-control-repair.sh repair
```

## License

MIT
